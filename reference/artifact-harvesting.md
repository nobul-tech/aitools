# Artifact Harvesting

## Intent

### Purpose

Be the single reference for artifact harvesting in aitools: why it exists
(source discipline), what must and must not be harvested, promoted or pruned
(criteria), and exactly how the SessionStart/SessionEnd/Stop hooks move files
from session scratch into `harvesting/`, the channel handoffs and the harvest
manifest (mechanism). Spec and mechanism are kept side by side, so it is plain
wherever the code is behind the spec.

### Scope

Source discipline and adoption rationale, harvest/prune/promote/generalize
criteria, the Python v2.0 hook pipeline (`shared/hooks/dispatch.py`,
`shared/hooks/ait_hooks/hooks/{session_start_init,session_catchup,harvest_session,session_archive,harness_db_sessionend}.py`,
and their installed helper `~/.aitools/bin/ait-harvest.py`, source
`scripts/ait-harvest.py`), the manifest lifecycle, channel touchpoints, safety
guards and multi-harness archiving. NOT the step-by-step harvesting and
promotion process or manifest edits (`/harvest` skill). NOT scratch directory
conventions and naming (`/scratch` skill). NOT the harness DB, KPI telemetry
or Stop hooks beyond the files they leave in scratch.

### Audience

Agents harvesting, promoting or pruning artifacts; agents changing the harvest
hooks or `scripts/ait-harvest.py`; agents designing harvesting improvements.

Version 1.4 (2026-12-31, mission Med21-001-refs-order-harvest).
v1.0 merged the rule `artifact-harvesting.md` and
`reference/framework-artifact-harvesting.md` into one document, and added a
description, rebuilt from the code, of what the SessionStart and SessionEnd
hooks actually do. v1.1: the hook fixes for gaps G1–G6 are in the code, and
sections 4–8 describe the fixed behaviour. v1.2: the Known gaps section was
removed (commander); the gap ids G1–G6 used below are defined in
`RELEASE_NOTES.md` v0.74.1. v1.3: updated for the multi-harness Python v2.0
hook engine (`shared/hooks/dispatch.py` + `shared/hooks/ait_hooks/hooks/*`),
installed-only `~/.aitools/bin/ait-harvest.py` resolution (`#196` / `HAK-6`),
session-ID-first scratch resolution (`HAK-7`), Antigravity no-`SessionEnd`
recovery (`SessionStart` catch-up + `Stop` checkpoint), and Antigravity /
Cursor transcript archiving (`archive_antigravity_sessions()` /
`archive_cursor_session()`). v1.4: PR #294 (incidents #188, #189): a git past
its budget is stopped without a kill, catch-up commits pending archives in
bounded batches, and each session keeps one archive (`_resolve_archive_dest()`);
the intent block moves to the heading shape, and the four untyped code fences
are marked `text`.

---

## 1. Governing principle

Every session produces artifacts beyond the primary deliverable: utility
scripts, exploration tools, research documents, prompt patterns. Each is a
tactical solution to a real problem. Left in scratch, they are lost.
Harvested and evaluated, they become candidates for harness improvement.

Two directories keep throwaway work apart from work that may be reusable:

| Directory | Tracked | Role |
|---|---|---|
| `.scratch/session-<name>/` | gitignored | Ephemeral working files of one session (or delegate) on one machine |
| `harvesting/` | tracked, except the manifest | Staging area: harvested artifacts waiting to be promoted or pruned, plus the harvest manifest. In aitools the manifest (`harvest-manifest.json`) is gitignored and machine-local (commander, 2026-11-13): each machine's harvester keeps its own, and a machine that has none starts an empty one |

Harvesting is automated: the hooks copy reusable scratch files at session end
and recover what an abrupt exit missed at the next session start, so no one
has to remember to save a script. Evaluation (promote or prune) is partly
automated (section 6) and partly a human or agent decision (`/harvest`
skill).

## 2. Source discipline

**Reuse engineering** (Disciplined Agile): deliberately identifying,
extracting, generalizing and publishing reusable assets from working code.
PMI/DA lifecycle: identify → obtain → generalize → validate → publish.

Extended with:

- **Staging pipeline** (Linux kernel `drivers/staging/`): code that works but
  is not mainline quality waits in staging with an explicit expectation:
  promote it or remove it. Staging is never a permanent parking lot.
- **Toil automation** (Google SRE): manual, repetitive, automatable work moves
  runbook → script → tool → platform. Harvested scripts are at the "script"
  stage; promotion moves them toward "tool".
- **Tactical-to-strategic programming** (Ousterhout): code written to solve
  an immediate problem may deserve investment to become a proper
  abstraction. The harvesting lifecycle is that bridge.

### How we adopted it

| Concept | aitools implementation | Status |
|---|---|---|
| Identify / obtain | `.scratch/` → `harvesting/` copy at SessionEnd (`harvest_session.py` via `dispatch.py` → `~/.aitools/bin/ait-harvest.py harvest`), recovered at SessionStart (`session_catchup.py` via `dispatch.py` → `~/.aitools/bin/ait-harvest.py catchup`, which is also the primary path on harnesses without `SessionEnd` such as Antigravity) | Implemented |
| Staging with expiry | Manifest `pruneAfter` = harvested + 30 days; SessionStart audit re-classifies past-due entries | Implemented (status only; files never deleted) |
| Generalize / validate | `/harvest review`: AI analysis of artifacts against the harness inventory, git history and KPIs | On demand only |
| Publish (promote) | `/harvest` skill: move or refactor into `scripts/`, `shared/skills/`, check scripts, `shared/shell/`; manifest `promoted` | Manual |
| KPI-driven lifecycle | Datadog metrics: inventory, age distribution, promotion rate, generalization actions (`plans/datadog-log-integration.md`) | Planned, not implemented: no hook or script emits harvest KPIs |

## 3. Criteria (spec) and what implements them

The criteria below are the governance spec. The "Implemented as" column says
what the code does today; where they differ, the code is behind the spec.
Not implemented: the "keep" flag, the 7-day promotion rule, manual-flag
semantics, the `aitools` sync candidate prompt, harvest KPIs, and the
"already committed elsewhere" exclusion; `type` is always `code`.

### 3.1 What MUST be harvested

At session end, every non-ephemeral file in the session scratch directory
that represents reusable work:

- Code (scripts, utilities, one-off tools)
- Prompts (patterns that produced good results)
- Research (evaluation documents, analysis outputs)
- Patterns (approaches that could be generalized)

### 3.2 What MUST NOT be harvested

| Spec | Implemented as (`_is_ephemeral()` in `scripts/ait-harvest.py`) |
|---|---|
| Harness bookkeeping (not in the original spec) | `.harvested`, `.intelligence-last-check`, `.pending-context.jsonl`, `events.jsonl`, and every name starting with `.` |
| Commit message files | Only names starting `commit-msg`. Other message files (`msg-*.txt`, `commit-1.txt`, PR bodies) are harvested |
| Build/check logs | Names ending `.log`; `.md` names containing `log`, `output` or `dump` |
| Temp output captures | Names ending `.tmp`. Other captures (`.txt`, `.out`, `.json`, `.tar`) are harvested |
| Files already committed to a permanent location | Not checked |

### 3.3 Pruning criteria

Spec: an artifact MUST be auto-pruned when ALL are true:

- Age > 30 days since harvested
- Zero references in git log
- Not flagged "keep" in the manifest
- Status is still `harvested` (never reached `candidate`)

Implemented as: once today is past `pruneAfter` (harvested + 30 days), an
entry whose status is neither `promoted` nor `pruned` becomes `pruned` if its
file name never appears in `git log --all` under `harvesting/`. There is no
"keep" flag. Pruning changes the manifest status only; the file stays in
`harvesting/` until someone deletes it.

### 3.4 Promotion criteria

Spec: an artifact becomes a promotion candidate when ANY is true:

- Referenced in git log (used in a commit)
- Manually flagged by user or agent
- Age > 7 days AND a similar pattern is detected in the harness inventory

Promotion candidates MUST be presented to the user for review.

Implemented as: only at the same past-`pruneAfter` audit, an entry whose
file name appears in `git log --all` under `harvesting/` becomes
`candidate`. "Referenced" therefore means "the harvested file itself was
committed to `harvesting/`", not "used in a commit". No entry becomes a
candidate before it is 30 days old. The 7-day rule is not implemented. A
manual flag is a hand edit of the manifest through the `/harvest` skill.

### 3.5 Generalization

Artifacts that solve a specific problem may generalize into harness tools.
Generalization is evaluated by `/harvest review` (AI analysis against the
harness inventory, git history and KPIs). Triggers:

- On demand: `/harvest review`. Implemented (skill-driven).
- `aitools` sync when candidates exist. **Not implemented**: `scripts/aitools`
  has no candidate prompt.
- Periodic Modal job for cross-session pattern analysis. Future.

## 4. Components

| Canonical Event | Hook module (`shared/hooks/ait_hooks/hooks/`) | Calls | Role in harvesting | Blocking |
|---|---|---|---|---|
| `session_start` | `session_start_init.py` (`session-start-init`) | `~/.aitools/bin/harness-db.py` | Consolidates scratch init and DB registration: creates `.scratch/session-<full session id>/` (reuses the session's legacy `session-<id[:10]>/` if it exists; `mktemp` fallback on unsafe/empty ID), writes `.scratch/.current-session` **only for `claude-code`** (preventing Antigravity/Cursor from clobbering live Claude Code sessions), counts stale dirs (>24 h), announces the newest handoff, and registers the session in Harness DB once | Synchronous |
| `session_start` | `session_catchup.py` (`session-catchup`) | `~/.aitools/bin/ait-harvest.py catchup --deadline 10` | Recovers what `SessionEnd` missed (and serves as the primary archiver/harvester on harnesses without `SessionEnd` such as Antigravity): reports a stale dotprofile `index.lock`, archives orphaned/grown Claude Code transcripts (`_catchup_archive`) and idle Antigravity transcripts (`archive_antigravity_sessions`), commits archives left uncommitted in bounded batches (`commit_pending_archives`), harvests idle scratch dirs with pending files, audits the manifest, and pushes the dotprofile | Synchronous, ~10 s budget |
| `session_end` | `harvest_session.py` (`harvest-session`) | `~/.aitools/bin/ait-harvest.py harvest` | Harvests this session's scratch dir (new or changed files only); skips Grok Build child `SessionEnd` events (`subagent_context_type`) and `AITOOLS_DEPLOY_IN_PROGRESS`. Registered on harnesses with `SessionEnd` (`claude-code`, `cursor`, `grok-tui`, `codex`, `gemini-cli`) | Synchronous |
| `session_end` | `session_archive.py` (`session-archive`) | `~/.aitools/bin/ait-harvest.py archive` | Copies Claude Code transcripts (and subagent transcripts) or Cursor transcripts (`--harness cursor` → `archive_cursor_session()`) to the dotprofile, commits those paths only, pushes; skips Grok Build child `SessionEnd` events | Detached (`start_new_session` / Windows `DETACHED_PROCESS`); returns at once |
| `session_end` / `stop` (`antigravity`) | `harness_db_sessionend.py` (`harness-db-sessionend`, `harness-db-stop-checkpoint`) | `~/.aitools/bin/harness-db.py` | Not harvesting: on `SessionEnd`, ends the DB session, processes `events.jsonl`, ships, and exports `.aitools/channel/running-estimate.json` (with `cwd=project_root`); on Antigravity `Stop` with `fully_idle: true`, runs a lightweight `process-events --session <id>` checkpoint only | Synchronous |
| `stop` | `intelligence_stop.py`, `command_channel_stop.py` | | Not harvesting, but write `.intelligence-last-check` and `events.jsonl` into the scratch dir (and Antigravity's egress adapter writes `.pending-context.jsonl` for single-drain `PreInvocation` delivery); the harvester never copies them | Every turn |

**Scratch names are never truncated.** A dir name is used verbatim
everywhere (harvested file names, routed handoff names, manifest `session`).
The 10-character form `session-<id[:10]>` survives only as a lookup fallback
for dirs created before 2026-10-31, and as the session DB file name
(`.aitools/sessions/<id[:10]>.db`) and Session Commander ID, which were
left as they are.

All lifecycle hooks are Python 3.10+ stdlib modules executed by
`@shared/hooks/dispatch.py` under per-hook exception isolation
(`fail_mode: "open"`). Hook registration lives in
`@shared/hooks/hooks-manifest.json` (v2.0) and is materialized into native
harness configs (`~/.claude/settings.json`, `~/.gemini/config/hooks.json`,
`~/.cursor/hooks.json`) by `@scripts/register-hooks.py` via
`scripts/setup-user-hooks.sh/.ps1`.

- **Installed-only helper resolution (`#196` / `HAK-6`)**: `resolve_installed_bin()`
  in `@shared/hooks/ait_hooks/runtime.py` resolves `ait-harvest.py` and
  `harness-db.py` **exclusively** from `~/.aitools/bin/` (deployed by
  `scripts/deploy-harness.sh/.ps1`). Hooks never execute
  `<project_root>/scripts/ait-harvest.py`, `~/.claude/hooks/ait-harvest.py`,
  or `~/repos/aitools/scripts/ait-harvest.py`, preventing untrusted project
  repositories from hijacking hook execution.
- **Session-ID-first scratch resolution (`HAK-7`)**: `resolve_session_dir()`
  in `@shared/hooks/ait_hooks/runtime.py` resolves
  `<project>/.scratch/session-<id>` (falling back to an existing legacy
  `session-<id[:10]>` dir) whenever `event.session_id` is non-empty, and
  never falls back to `.scratch/.current-session` for a known session ID.
  Only `claude-code` writes `.scratch/.current-session` during transition;
  Antigravity and Cursor never write it. For Antigravity sessions outside a
  git repo, scratch/pending-context can fall back to
  `<artifactDirectoryPath>/scratch/` (e.g.
  `~/.gemini/antigravity/brain/<id>/scratch/`), which sits outside any repo's
  `.scratch/` and is not swept by `_catchup_harvest()`.

Harnesses may invoke hooks of one event in parallel or sequentially in a
`dispatch.py` group (`session_start`). Since v1.1 any startup race between
`session_start_init.py` and `session_catchup.py` is harmless: catch-up never
resolves a dir through `.current-session` and skips the current session's
own dir by `session_id` (G1).

## 5. Flow

### 5.1 Session lifecycle

```text
 SESSION START   (dispatch.py --event SessionStart --group session_start)
 ==========================================================================================
  session_start_init.py                        session_catchup.py
  |- dir = .scratch/session-<full id>/         '- ~/.aitools/bin/ait-harvest.py catchup --deadline 10
  |    (legacy session-<id[:10]>/ of the          |- AITOOLS_DEPLOY_IN_PROGRESS set? -> skip all
  |     same session reused if present;           |- acquire ~/.aitools/locks/harvest.lock
  |     unsafe or empty id -> mktemp)             |    live holder -> skip all (never blocks)
  |- write .scratch/.current-session              |- [L] dotprofile .git/index.lock > 10 min old?
  |    (claude-code ONLY; never Antigravity/      |      -> log + print a warning (never deleted)
  |     Cursor)                                   |- [A1] ARCHIVE Claude transcripts, ALL projects
  |- print "Stale scratch dirs: N"                |      ~/.claude/projects/*/*.jsonl
  |- print "Handoff available: <newest>"          |      skip: own session, empty, mtime < 30 min,
  |    (every *.md in .aitools/channel/           |            < 3 records, archive not smaller
  |     handoffs/, newest by leading date)        |      --> archive_claude_session()  (5.4)
  '- ~/.aitools/bin/harness-db.py init +          |- [A2] ARCHIVE Antigravity transcripts, ALL projects
       session start (once)                       |      ~/.gemini/antigravity*/brain/<id>/.system_generated/logs/transcript.jsonl
                                                  |      skip: symlinks, own session, empty, mtime < 30 min,
                                                  |            archive not smaller
                                                  |      --> archive_antigravity_sessions()  (5.4)
                                                  |- [C] COMMIT archive files left uncommitted
                                                  |      under <dotprofile>/sessions/, in batches
                                                  |      (at most 100 files, 64 MiB; removed paths
                                                  |      staged with git rm --cached); none started
                                                  |      with < 2 s left or while an index.lock
                                                  |      exists; pushed once, after the last batch
                                                  |- [H] HARVEST scratch dirs, THIS repo
                                                  |      every .scratch/session-* except own
                                                  |      (full or legacy name), with pending
                                                  |      files, idle >= 30 min
                                                  |      --> harvest_scratch(dir by path)  (5.2)
                                                  |- [M] AUDIT the harvest manifest once  (6)
                                                  '- [P] PUSH dotprofile if ahead of upstream
                                                  (lock heartbeat between steps; released in finally)

 DURING THE SESSION
 ==========================================================================================
  agents (Write / write_file) --------------> .scratch/session-<full id>/<files>
  delegates (any name length) --------------> .scratch/session-<name>/<files>   (/scratch skill)
  Antigravity out-of-repo scratch ----------> ~/.gemini/antigravity/brain/<id>/scratch/  (not harvested)
  intelligence_stop.py (Stop) --------------> <session dir>/.intelligence-last-check
  Antigravity PreToolUse/PostToolUse -------> <session dir>/.pending-context.jsonl
                                               (drained on next PreInvocation injectSteps)
  Stop + PreToolUse guards -----------------> <session dir>/events.jsonl
                                               (session-ID-first via resolve_session_dir(), HAK-7)

 SESSION END   (harnesses with supportsSessionEnd: true — Claude Code, Cursor, Grok TUI, Codex, Gemini CLI)
 ==========================================================================================
  harvest_session.py ---------> ~/.aitools/bin/ait-harvest.py harvest --> harvest_scratch(own dir)  (5.2)
  session_archive.py (detach)-> ~/.aitools/bin/ait-harvest.py archive --> archive_claude_session() /
                                                                          archive_cursor_session()  (5.4)
  harness_db_sessionend.py ---> ~/.aitools/bin/harness-db.py end / process-events / ship / export
                                   '--> .aitools/channel/running-estimate.json  (tracked)

  Harnesses WITHOUT SessionEnd (Antigravity: supportsSessionEnd: false):
  - Stop (`fully_idle: true`): harness_db_sessionend.py (`harness-db-stop-checkpoint`) runs
    `harness-db.py process-events --session <id>` only (lightweight non-blocking checkpoint).
  - Transcript archiving and repo `.scratch/session-*` harvesting run at the next SessionStart
    through `session_catchup.py` ([A2] and [H]) once idle >= 30 min.

  If any SessionEnd hook is cut off (crash, sleep, kill, offline), the next
  SessionStart catch-up [A1]/[A2]/[C]/[H] recovers it.
```

### 5.2 `harvest_scratch()`: scratch to harvesting

```text
  input: a dir (catch-up passes each dir by path)  OR  a session id (SessionEnd)
     |
     v
  dir given? -> use it as is
  else resolve_session_dir(id):
       .scratch/session-<full id>/  ->  .scratch/session-<id[:10]>/ (legacy)
       ->  no id at all: the dir in .scratch/.current-session
       (a known id never falls back to the pointer)
     |   none found -> log "no session dir", return
     v
  tag = dir name after "session-", verbatim
  record = <dir>/.harvested  (JSON: file -> size + mtime at its harvest;
                              legacy timestamp marker: files not modified
                              after it count as harvested)
     |
     v
  for each top-level FILE in dir, sorted (subdirectories are ignored)
     |
     |-- ephemeral? (5.3) -------------------- yes --> skip (counted; left in scratch)
     |-- unchanged since its recorded harvest? yes --> skip (counted)
     |
     |-- name starts "handoff"? -------------- yes --> copy to
     |                                                 .aitools/channel/handoffs/
     |                                                   <date>_session-<tag>_<name>
     |                                                 (tracked, no manifest entry)
     v
  copy to harvesting/<date>_session-<tag>_<name>
          (name taken? harvesting/<date>_<n>_session-<tag>_<name>, n = 1, 2, ...)
     |
     '--> manifest entry: status=harvested, pruneAfter=date+30d       (6)
     |
     v  after the loop
  write the manifest atomically (temp file + os.replace), only if something was harvested
  delete .scratch/.current-session ONLY if it names this dir   (G6)
  write <dir>/.harvested atomically: the record plus every file copied now
  log "harvest <tag>: N harvested, U unchanged since last harvest, M ephemeral skipped"
```

`<date>` is today's UTC date at harvest time, not the session's date.
Copies use `shutil.copy2`; scratch files are never moved or deleted. A file
that changed after its harvest is copied again (a new version, so it gets the
`_<n>_` collision name on the same day).

### 5.3 Classification (`_is_ephemeral()`)

Checked in this order, on the file name (case-insensitive):

| Rule | Result |
|---|---|
| `.harvested`, `.intelligence-last-check`, `.pending-context.jsonl`, `events.jsonl`, or any name starting with `.` | Ephemeral (harness bookkeeping) |
| Starts with `commit-msg`, or ends with `.log` or `.tmp` | Ephemeral |
| Extension `.py .sh .ps1 .js .ts .go .rs .pl` | Harvest |
| `.json`: starts with `package-lock`, `node_modules` or `tsconfig`, or ends with `.config.json` | Ephemeral |
| Any other `.json` | Harvest |
| `.md` whose name contains `log`, `output` or `dump` | Ephemeral |
| Any other `.md` | Harvest |
| `.yaml .yml .toml .csv .sql .html .txt` | Harvest |
| Anything else: no extension, other `.jsonl`, `.diff`, `.patch`, `.tar`, `.out` | Harvest (never silently dropped) |

Handoff routing (`handoff*`) is decided after this check: `handoff-notes.log`
is ephemeral, not routed.

### 5.4 Transcript archiving: transcripts to the dotprofile

Not harvesting proper, but multi-harness transcript archiving shares the
installed helper (`~/.aitools/bin/ait-harvest.py`), the single-flight lock,
and `SessionStart` catch-up.

**Claude Code (`archive_claude_session()` in `scripts/ait-harvest.py`):**

```text
  transcript (~/.claude/projects/<dir>/<session-id>.jsonl)
     |  dotprofile = config.json userRepoPath (missing/unset -> skip, logged)
     |  zero-byte -> skip
     v
  project = git root name of the transcript's first recorded cwd
            (repo gone -> sanitized cwd name; no cwd -> sanitized projects-dir name)
  dest    = one archive per session (_resolve_archive_dest(), #189):
            an existing <any date>_<id8>.jsonl of the SAME session (same <id8>,
            same first 4 KiB; an empty archive counts) is reused and keeps its
            date (the newest-dated one when several exist); else
            <dotprofile>/sessions/<project>/<mtime-date>_<id8>.jsonl
     |  <mtime-date>_<id8>.jsonl holds another session or cannot be read
     |      -> not written over, not archived (logged)
     |  dest exists and is not smaller than the transcript -> skip "already archived"
     |  dest smaller (the session grew: resumed or continued) -> copy again   (G5)
     v
  copy transcript; copy each subagents/*.jsonl (two layouts probed) as
       <date>_<id8>_<subagent file stem>.jsonl, <date> = the date in dest's
       name (a reused archive's date)  (named after the file, so a
       later subagent never shifts earlier names; a grown copy is replaced; a
       byte-identical legacy <date>_<id8>_subagent-<n>.jsonl is not duplicated)
     v
  git add + git commit -- <those paths only>   (other staged dotprofile work is
       never swept into the commit)
       "Archive session ..." / "Update archived session ..."
  push only if: no merge/rebase in progress, origin exists, upstream set, HEAD not detached;
  pull --rebase first unless tracked files are dirty; every git call deadline-bounded
  (stopped without kill, #188: section 8); no pull or push while a git left running
  after a timeout may still hold the index
  (any failure: log the reason; files left uncommitted are committed by catch-up [C])
```

**Antigravity (`archive_antigravity_sessions()` in `scripts/ait-harvest.py`):**
Wired into `catchup()` because Antigravity has no `SessionEnd` event. Scans
`~/.gemini/antigravity*/brain/<id>/.system_generated/logs/transcript.jsonl`,
rejecting any symlinked directory or file along the scan path, and skipping
zero-byte files, active transcripts (mtime < 30 min), the current `session_id`,
and unchanged archives (`dest_size >= src_size`). Derives `project` from the
first recorded workspace path (`_first_record_workspace_cwd()` inspecting up
to 50 leading JSONL records; fallback `"antigravity"`), copies to
`<dotprofile>/sessions/<project>/<date>_<id8>.jsonl`, and commits/pushes only
that path. The archive name follows the same one-archive-per-session rule
(`_resolve_archive_dest()`, #189): an existing archive of the same session
under any date is reused and keeps its date (the newest-dated one when several
exist), and a `<date>_<id8>.jsonl` that holds another session is not written
over.

**Cursor (`archive_cursor_session()` in `scripts/ait-harvest.py`):**
Invoked on Cursor `SessionEnd` by `session_archive.py`
(`~/.aitools/bin/ait-harvest.py archive --harness cursor --transcript <path>`).
Rejects missing, zero-byte, or symlinked transcript paths, derives `project`
from `cwd` / first recorded workspace / parent directory (fallback `"cursor"`),
copies idempotently (re-copying only when grown) to
`<dotprofile>/sessions/<project>/<date>_<id8><ext>`, and commits/pushes only
that path. The same one-archive-per-session rule applies
(`_resolve_archive_dest()`, #189): an existing archive of the same session
under any date is reused and keeps its date, and a `<date>_<id8><ext>` that
holds another session is not written over.

The archive file prefix stays 8 characters across all harnesses; that is an
archive name, not a scratch name.

## 6. The harvest manifest

The manifest lives in `harvesting/` of each project and is governed data:
read and change it through the `/harvest` skill (schema and editing rules
are there). The hooks write it as follows.

| Writer | When | What |
|---|---|---|
| `harvest_scratch()` | SessionEnd, catch-up [H] | Adds one entry per harvested file, keyed by its `harvesting/` file name: `harvested` (date), `session` (`<project>/<date>_<tag>`), `description` ("Auto-harvested from session scratch"), `type` (always `code`), `language` (from extension; `null` when unknown), `status` (`harvested`), `promotedTo` (`null`), `pruneAfter` (date + 30 days). Creates the manifest with `meta` `{schemaVersion, lastAudit: null}` if missing; an unreadable manifest is logged and replaced with a fresh one |
| `_audit_manifest()` | catch-up [M], once per SessionStart | For entries past `pruneAfter` and not `promoted`/`pruned`: one `git log --all --name-only -- harvesting` pass; name found → `candidate`, else → `pruned`. Sets `meta.lastAudit` when anything changed. Deadline-bounded; on git failure every past-due entry becomes `pruned` |
| `/harvest` skill (agent or user) | By hand | Corrects `description`/`type`/`language`; promotes (`promoted`, `promotedTo`) |

The per-dir harvest record (`<scratch dir>/.harvested`) is not the
manifest. It stays in scratch and only answers "has this file, at this size
and mtime, been copied already?":

```json
{"version": 1, "lastHarvest": "<UTC>", "files": {"<name>": {"size": 123, "mtime": 1761950000.0}},
 "legacyTime": 1761900000.0}
```

`legacyTime` appears only when the dir carried a pre-v1.1 timestamp-only
marker; files not modified since then count as harvested.

Status lifecycle:

```text
              harvest_scratch()
   (file) -----------------------> harvested
                                       |
                    catch-up audit, only once today > pruneAfter (harvested + 30 d)
                                       |
              +------------------------+------------------------+
              | file name ever committed under harvesting/      | never committed
              v                                                 v
          candidate                                          pruned   (file kept; delete by hand)
              |
              | /harvest skill: approved and moved/refactored into the harness
              v
          promoted   (promotedTo = <target path>)
```

The hooks never commit the project repo. Harvested files and manifest
updates stay as working-tree changes in `harvesting/` until someone commits
the files (`/harvest` skill, "Commit the artifact"; in aitools the manifest
is gitignored, so only the harvested files are committed). Because
"referenced in git" means "committed under `harvesting/`", committing
`harvesting/` is what turns entries into candidates at their next audit.

## 7. Channel interaction

| Touchpoint | Direction | Detail |
|---|---|---|
| `.aitools/channel/handoffs/` | scratch → channel | `harvest_scratch()` copies every non-ephemeral `handoff*` file from scratch to `<date>_session-<tag>_<name>` here (tracked, Channel exception: committed direct to main). No manifest entry. Copied again only when the scratch file changed |
| `.aitools/channel/handoffs/` | channel → session | `session_start_init.py` counts every top-level `*.md` here and announces the one with the latest leading `YYYY-MM-DD` (undated legacy names rank last). Issue #138 tracks settling one naming scheme |
| `.aitools/channel/running-estimate.json` | DB → channel | Written by `harness_db_sessionend.py` at `SessionEnd` on harnesses that support it (not by the harvester; Antigravity's `Stop` checkpoint only runs `process-events`); listed because it is the other `SessionEnd` carry-forward into the channel |
| `.aitools/channel/relay.md`, `channel/session-*/` | none | The harvester neither reads nor writes them |

## 8. Safety guards

- **Never deletes scratch.** An early `SessionStart` scratch initializer once
  removed stale dirs and destroyed 30 unharvested artifacts (2026-03-21).
  Since then `session_start_init.py` only counts stale dirs,
  `harvest_scratch()` only copies, and the audit only changes status. The
  harvest record (not deletion) makes a dir settle.
- **Installed-only helper execution (`#196` / `HAK-6`) & symlink rejection.**
  Hooks resolve `ait-harvest.py` and `harness-db.py` exclusively from
  `~/.aitools/bin/` (never `<project_root>/scripts/`), and
  `archive_antigravity_sessions()` / `archive_cursor_session()` refuse
  symlinked directories and transcript files.
- **Hooks never break the host harness.** `@shared/hooks/dispatch.py`
  isolates every hook exception (`fail_mode: "open"`), absorbs
  `BrokenPipeError`, and logs dispatcher/hook warnings to
  `~/.aitools/logs/hook-dispatch.log` (5 MB × 5, `[UTC] [hook-dispatch]
  [level]`). `ait-harvest.py` logs to `~/.aitools/logs/ait-harvest.log`
  (5 MB × 5, `[UTC] [ait-harvest] [level]`), and its top-level `except` logs
  any unhandled error and returns 0.
- **Single-flight catch-up.** `~/.aitools/locks/harvest.lock`, created with
  `O_CREAT|O_EXCL` (atomic on POSIX and Windows). The holder refreshes a
  heartbeat; a contender steals only when the heartbeat is older than 90 s
  and the dotprofile has no live `.git/index.lock` (one older than 10
  minutes counts as stale), otherwise it skips its sweep. Released in
  `finally` and `atexit`. SessionEnd `harvest` and `archive` do not take the
  lock.
- **Stale dotprofile index lock.** Catch-up reports a `.git/index.lock` older
  than 10 minutes in the log and on stdout (`SessionStart` injects it into
  agent context — stdout on Claude Code, `injectSteps.systemMessage` on
  Antigravity). It never deletes it: a live git may own it.
- **No git is killed (#188).** A git past its budget gets SIGTERM on POSIX
  and is left to finish on Windows (or on POSIX when it has not exited 5 s
  after SIGTERM), so it removes its own `index.lock` (`_stop_timed_out_git()`
  via `_git()`; output goes to temp files, not pipes). `_pull_and_push()`
  runs no pull or push while one is left running; the commit is kept and the
  next run pushes.
- **Archive commits are scoped.** `git commit -- <paths>`: only the archive
  files, never other work staged in the dotprofile.
- **Liveness.** The global transcript sweeps (Claude Code and Antigravity)
  skip any transcript modified in the last 30 minutes and the current session
  (stdin `session_id`, never a DB lookup). The scratch sweep skips the
  current session's own dir by name and any dir modified in the last 30
  minutes (another live session or delegate in the same repo).
- **Deadline.** Catch-up has a 10 s budget enforced in Python (no portable
  `timeout(1)`); each sweep stops cleanly when it is spent.
- **Atomic writes** for the manifest and the harvest record (temp file +
  `os.replace`).
- **Deploy guard.** `AITOOLS_DEPLOY_IN_PROGRESS=1` makes catch-up and
  `SessionEnd` harvest/archive hooks skip.
- **Detached archive.** Claude Code gives SessionEnd hooks a short grace
  window; the synchronous copy + commit + push overran it ("Hook cancelled"
  on every exit), so `session_archive.py` spawns `~/.aitools/bin/ait-harvest.py
  archive` detached (`start_new_session=True` on POSIX; `DETACHED_PROCESS |
  CREATE_NEW_PROCESS_GROUP` on Windows).

## 9. Maintenance and implementing artifacts

| Artifact | Role |
|---|---|
| `shared/skills/harvest/SKILL.md` (`/harvest`) | Process: harvest by hand, manifest schema and edits, promotion, pruning, `/harvest review`, KPI definitions |
| `/scratch` skill, user rule `scratch.md` | Scratch directory, naming, delegate scratch dirs |
| `shared/hooks/dispatch.py`, `shared/hooks/hooks-manifest.json` | Multiplexed cross-harness hook dispatcher and v2.0 registration manifest |
| `shared/hooks/ait_hooks/hooks/session_start_init.py` | SessionStart: scratch dir, Claude-only pointer, handoff discovery, Harness DB init |
| `shared/hooks/ait_hooks/hooks/session_catchup.py` | SessionStart → installed `~/.aitools/bin/ait-harvest.py catchup` |
| `shared/hooks/ait_hooks/hooks/harvest_session.py` | SessionEnd → installed `~/.aitools/bin/ait-harvest.py harvest` |
| `shared/hooks/ait_hooks/hooks/session_archive.py` | SessionEnd (detached) → installed `~/.aitools/bin/ait-harvest.py archive` |
| `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` | SessionEnd DB finalizer + Antigravity `Stop` (`fully_idle`) `process-events` checkpoint |
| `scripts/ait-harvest.py` | All Claude Code, Antigravity, and Cursor archive, harvest, catch-up, and audit logic (stdlib Python 3.10+; deployed to `~/.aitools/bin/ait-harvest.py` by `scripts/deploy-harness.sh/.ps1`) |
| `scripts/harness-db.py` (`find_session_scratch_dir`), `shared/hooks/ait_hooks/hooks/intelligence_stop.py` | Find the full-id or legacy scratch dir for `events.jsonl` and the intelligence marker |
| `tests/harvest/test-ait-harvest.py`, `tests/hooks/test-ait-hooks-lifecycle.py` | Unit tests for G1–G6, Antigravity/Cursor archiving, `#196` installed-only bin resolution, and lifecycle hooks (CI: linux, macOS, Windows) |
| `harvesting/` | Tracked staging directory and the harvest manifest (`/harvest` skill) |

When changing the harvest logic: change `scripts/ait-harvest.py`, keep the
hook modules thin, preserve the installed-only `~/.aitools/bin/` resolution,
never-delete, and fail-open guards, run `tests/harvest/test-ait-harvest.py`
and `tests/hooks/test-ait-hooks-lifecycle.py`, and update sections 4–6 of this
file in the same change.

## Cross-references

- Harvesting process and manifest: `/harvest` skill
- Scratch files: `/scratch` skill
- Framework registry: `/frameworks` skill
- Workspace layout (`.scratch/`, `harvesting/`, channel): `@.claude/rules/aitools-workspace.md`
- Logging: `@reference/logging.md`
- Hook rollout and lifecycle: `@.claude/rules/hook-rollout.md`, `@.claude/rules/hook-lifecycle.md`
- Per-harness operational contracts: `@reference/tool-ops-claude-code.md`, `@reference/tool-ops-antigravity.md`
- Datadog integration (planned KPIs): `@plans/datadog-log-integration.md`
- Archive design: `@plans/harvest-archive-resilience.md`
- Handoff naming incident: issue #138
