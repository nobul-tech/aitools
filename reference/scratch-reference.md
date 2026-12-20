# Scratch reference

**Intent**: **Purpose**: Hold the `/scratch` material that is not needed to place a session's temp files: directory identity and hook creation, `.current-session`, harvester classification, harvest lifecycle, and standing-order-guard enforcement. **Scope**: Reference detail moved out of `shared/skills/scratch/SKILL.md`. **Audience**: An agent that needs hook or harvester facts behind `/scratch`, and any agent changing the scratch hooks or `scripts/ait-harvest.py`.

v1.0 (2026-12-19). Split from `/scratch`. A version, not a draft (D-DEL5).

The skill holds the process. This file holds the hook, harvester and lifecycle facts the skill points to. Every claim cites the file it comes from.

## Directory identity

`<root>` is the git toplevel of the session's working directory (`git rev-parse --show-toplevel`), or the working directory itself outside a repo. The session directory is `<root>/.scratch/session-<id>/`.

`<id>` is the full session id, used verbatim: Claude Code session id, Antigravity `Conversation ID`, Cursor / Grok Build session id. Safe characters are `[A-Za-z0-9._-]+`. Names are never truncated to 10 characters (`scripts/ait-harvest.py` `_scratch_tag()`; `shared/hooks/ait_hooks/hooks/session_start_init.py`).

`session_start_init.py` (invoked via `shared/hooks/dispatch.py`) creates the directory and prints:

```
Session scratch directory: /Users/me/repos/proj/.scratch/session-10cf255a-c412-4e89-9b21-7f3a1d2e3f4a
```

On an unsafe or empty id it falls back to `tempfile.mkdtemp(prefix="session-", dir=<scratch root>)` (`session_start_init.py`). A pre-2026-10-31 legacy directory `session-<id[:10]>/` is reused only when it already exists and the full-id directory does not (`LEGACY_SCRATCH_PREFIX_LEN = 10` in `scripts/ait-harvest.py`; lookup in that file and in SessionEnd). The 10-character prefix is a read-only fallback. A directory name is never cut to that length (gap G1; `RELEASE_NOTES.md` v0.74.1).

When a session id is known, hooks and `scripts/ait-harvest.py` resolve `<root>/.scratch/session-<full id>/` and never consult `.scratch/.current-session`. `.current-session` is consulted only when there is no session id (`scripts/ait-harvest.py` harvest lookup).

`.scratch/` is gitignored. The workspace rule `.claude/rules/aitools-workspace.md` records that the proposed move to `.aitools/scratch/` is not implemented: hooks and `ait-harvest.py` use `.scratch/` at the repo root.

## `.current-session`

`session_start_init.py` writes `<root>/.scratch/.current-session` **only** for harness `claude-code`. It refuses a symlink pointer. Antigravity, Cursor and Grok Build never write it, so they cannot clobber a live Claude Code session in the same checkout.

The file is one pointer per checkout. Any Claude Code session start overwrites it. Harvest clears it only if it still names that session's directory (gap G6).

Treat it as a read-only hint, not a fact. Use it only if it names `session-<your id>`. Agents on Antigravity, Cursor / Grok Build, and every delegate never create or overwrite it.

## Finding the directory when the hook line is missing

Covered as process in the skill. Implementation notes:

- Delegates, background sessions and cloud agents get no SessionStart hook.
- After Claude Code compaction the `Session scratch directory:` line may be gone; resolve from the full session id.
- Antigravity live canary for global `~/.gemini/config/hooks.json` loading is recorded in `reference/tool-ops-antigravity.md`. Until the hook line is present, the agent creates the directory.

Antigravity's built-in `~/.gemini/antigravity/brain/<id>/scratch/` is for non-repo work only (`reference/tool-ops-antigravity.md` "Scratch Files and Artifacts").

## Git worktrees

Each worktree is its own git toplevel and has its own `.scratch/`. The harvester sweeps only the `.scratch/` of the root the session started in (`scripts/ait-harvest.py`; `reference/artifact-harvesting.md`). `git worktree remove` deletes the worktree tree, including its `.scratch/`. Carry-forward files go to a tracked path on the worktree branch.

## Harvester classification

`_is_ephemeral()` in `scripts/ait-harvest.py` decides. Spec vs code: `reference/artifact-harvesting.md` section 3.2. Harvest copies; it does not delete (`harvest_scratch` in `scripts/ait-harvest.py`). Only **top-level files** of the session directory are considered. Files in subdirectories are never harvested.

A file is ephemeral (left in scratch, not copied) when any of these hold:

| Rule | Match |
|---|---|
| Harness bookkeeping | `.harvested`, `.intelligence-last-check`, `events.jsonl`, and every name starting with `.` (`.pending-context.jsonl` is covered by the leading-dot rule) |
| Commit messages | name starts with `commit-msg` (case-insensitive) |
| Logs and throwaway captures | name ends with `.log` or `.tmp` |
| JSON lock / config dumps | `.json` whose name starts with `package-lock`, `node_modules` or `tsconfig`, or ends with `.config.json` |
| Markdown mistaken for logs | `.md` whose name contains `log`, `output` or `dump` |

A file is harvested when it is not ephemeral. Code extensions (`.py`, `.sh`, `.ps1`, `.js`, `.ts`, `.go`, `.rs`, `.pl`) are never ephemeral by extension. Other `.json` files are harvested. Artifact extensions `.yaml`, `.yml`, `.toml`, `.csv`, `.sql`, `.html`, `.txt` are harvested. An unknown extension is harvested (`_is_ephemeral` returns false). The comment on that return says "harvest with warning"; `harvest_scratch()` copies the file and does not log a separate unknown-extension warning.

Consequences the skill's naming table relies on:

- `commit-msg.txt` and `commit-msg-<topic>.txt` stay in scratch.
- `msg-fix.txt`, `commit-1.txt` and `pr-body.md` are harvested.
- `S2-Catalog.md` is harvested; `S2-catalog-log.md` is not.
- `build.log` and `notes.tmp` stay in scratch.

Harvested copies are named `<UTC date>_session-<tag>_<original name>`, where `<tag>` is the scratch directory name after `session-`, verbatim, never truncated (`_scratch_tag()`). A collision adds `_<n>_`. Files whose name starts with `handoff` are copied to `.aitools/channel/handoffs/` with the same date and tag prefix. The `/harvest` skill currently describes the harvested name as `session-<id10>`; the code uses the verbatim tag.

## Lifecycle

Nothing in `.scratch/` is deleted by the harness.

| Event | Hook | What it does for scratch |
|---|---|---|
| SessionStart | `session_start_init.py` via `dispatch.py` | Creates or reuses the session directory; prints the path; counts `session-*` directories older than 24 hours and leaves them |
| SessionStart | `session_catchup.py` via `dispatch.py` | Runs installed `~/.aitools/bin/ait-harvest.py catchup --deadline 10` (`#196`). Harvests other `session-*` directories in this root that have new or unharvested files, skipping live directories and the current session's own directory (full id or legacy 10-char) |
| SessionEnd | `harvest_session.py` via `dispatch.py` | On harnesses with `SessionEnd` (Claude Code, Cursor, Grok Build, Codex, Gemini CLI): runs installed `~/.aitools/bin/ait-harvest.py harvest`. Copies non-ephemeral top-level files, writes `.harvested`, clears `.current-session` only if it still names that session |
| Stop (Antigravity) | `harness_db_sessionend.py` | Lightweight DB checkpoint only. Does not harvest |

Antigravity has no `SessionEnd` event (`supportsSessionEnd: false`; `reference/tool-ops-antigravity.md`). Scratch is harvested at the next SessionStart catch-up on a harness that runs it, or by a manual `/harvest` (`python3 ~/.aitools/bin/ait-harvest.py catchup --cwd <repo>` or `harvest --session <id> --cwd <repo>`; Windows: `python`). Process: `/harvest` skill.

Old session directories accumulate until someone removes them by hand, with a cleanup script, not an inline `rm` glob.

A harvested copy is renamed and reaches other machines only after someone commits `harvesting/`. Scratch itself never leaves the machine.

## Standing-order-guard

`standing_order_guard.py` via `dispatch.py` checks shell commands of 4+ lines and `&&`, `||`, `;`, `$(...)`, backticks, and related checks. Claude Code: enforce. Antigravity, Cursor / Grok Build, and Tier-2 harnesses: observe (`shared/hooks/hooks-manifest.json`; `.claude/rules/hook-rollout.md`). Self-enforce while a harness is in observe or hooks are not deployed.

The guard is why commit messages, PR bodies and complex scripts go in scratch files written with the file-write tool, then used with `git commit -F` or `gh ... --body-file`.

## Cross-references

- Process: `shared/skills/scratch/SKILL.md`
- Governing rule: `shared/rules/scratch.md`
- Harvest criteria and hook pipeline: `reference/artifact-harvesting.md`
- Harvest process: `shared/skills/harvest/SKILL.md`
- Workspace paths: `.claude/rules/aitools-workspace.md`
- Antigravity scratch: `reference/tool-ops-antigravity.md`
- Grok Build scratch ignore behaviour: `reference/tool-ops-grok-build.md`
- Hook dispatcher: `shared/hooks/dispatch.py`, `shared/hooks/hooks-manifest.json`
- SessionStart: `shared/hooks/ait_hooks/hooks/session_start_init.py`, `shared/hooks/ait_hooks/hooks/session_catchup.py`
- SessionEnd / Antigravity Stop: `shared/hooks/ait_hooks/hooks/harvest_session.py`, `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py`
- Harvester: `scripts/ait-harvest.py`, deployed to `~/.aitools/bin/ait-harvest.py`
- Index: `reference/README.md`
