"""ait_hooks.hooks.compaction_handoff -- 5-event compaction handoff hook (PR #205 parity).

Intent:
    Purpose: Carry a session's `/handoff` across context compactions in Claude
    Code, Grok Build, Codex CLI, and OpenCode across 5 lifecycle events
    (`stop`, `pre_compact`, `post_compact`, `session_start` [source="compact"],
    and `post_tool_use` [Grok Build]), delivering the note on `post_compact`
    for Codex and OpenCode, deduplicating Codex `PostCompact` and
    `SessionStart` [source="compact"] so each compaction delivers once, and
    preserving 100% of PR #205 security invariants (`B-1` symlink/mode
    hardening and ignoring arbitrary external paths inside `<id>.pending`,
    `B-3` top-level `session_id` only, `B-5` explicit JSON `null`/`""`
    `subagentType` stays main-session, `NB-6` fresh record on a 2nd compaction
    within 30 min without `PreCompact`, `NB-8` dangling `.pending` symlinks,
    `NB-9` atomic `0600` LF writes) via `ait_hooks.state`.
    Scope: `HOOK_ID`, `evaluate()`, and state/note/summary helpers. NOT harness
    wire adapters (`adapters/`) or SessionStart scratch init (`session_start_init.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import re
import stat
import time
from collections.abc import Mapping
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext
from ait_hooks.state import (
    claim_exclusive_marker,
    dir_is_safe,
    ensure_state_dir,
    prune_old_files,
    sanitize_token,
    state_dir_path,
    state_is_safe,
    write_atomic,
)

HOOK_ID = "compaction-handoff"
STATE_SUBDIR = "compaction"
STALE_MINUTES = 30
STALE_SECONDS = STALE_MINUTES * 60
POST_COMPACT_DEDUP_SECONDS = 60
PRUNE_MAX_AGE_DAYS = 7
NOTE_MAX_CHARS = 2000
SUMMARY_MAX_CHARS = 1500

_PRUNE_SUFFIXES: tuple[str, ...] = (
    ".last-reply.txt",
    ".precompact-reply.txt",
    ".json",
    ".pending",
    ".delivered",
)
_TMP_FILE_RE = re.compile(r"\.tmp\.[0-9]+$", re.ASCII)
_GROK_RAW_EVENTS = frozenset({"stop", "pre_compact", "post_compact", "post_tool_use"})
_RECORD_STR_KEYS: tuple[str, ...] = (
    "session_id",
    "harness",
    "time",
    "trigger",
    "transcript_path",
    "cwd",
    "snapshot",
    "reply_saved_at",
    "written_by",
)


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _utc_from_epoch(epoch_sec: float) -> str:
    return datetime.fromtimestamp(epoch_sec, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _effective_env(config: Mapping[str, Any]) -> Mapping[str, str]:
    raw_env = config.get("env")
    if isinstance(raw_env, Mapping):
        return {str(k): str(v) for k, v in raw_env.items()}
    return os.environ


def _tmp_root_from_config(config: Mapping[str, Any]) -> Path | None:
    raw_tmp = config.get("tmp_root")
    if isinstance(raw_tmp, Path):
        return raw_tmp
    if isinstance(raw_tmp, str) and raw_tmp.strip():
        return Path(raw_tmp)
    return None


def _is_grok(event: CanonicalEvent, env: Mapping[str, str]) -> bool:
    if event.harness in ("grok-tui", "grok"):
        return True
    if env.get("GROK_HOOK_EVENT", "").strip():
        return True
    if isinstance(event.raw, Mapping):
        raw_ev = event.raw.get("hookEventName")
        if isinstance(raw_ev, str) and raw_ev in _GROK_RAW_EVENTS:
            return True
    return False


def _harness_label(event: CanonicalEvent, is_grok: bool) -> str:
    if is_grok:
        return "grok"
    if event.harness == "claude-code":
        return "claude"
    return event.harness


def _extract_raw_subagent_type(raw: Mapping[str, Any]) -> str:
    """PR #205 B-5: explicit JSON null or empty string stays main-session (`""`)."""
    for key in ("subagentType", "subagent_type"):
        val = raw.get(key)
        if isinstance(val, str) and val.strip():
            return val
    return ""


def _lstat_exists(path: Path) -> bool:
    try:
        os.lstat(path)
        return True
    except OSError:
        return False


def _is_regular_non_symlink(path: Path) -> bool:
    try:
        st = os.lstat(path)
    except OSError:
        return False
    return not stat.S_ISLNK(st.st_mode) and stat.S_ISREG(st.st_mode)


def _str_field(record: Mapping[str, Any], key: str) -> str:
    val = record.get(key)
    return val if isinstance(val, str) else ""


def _serialize_record(
    record: Mapping[str, Any],
    *,
    delivered: bool,
    delivered_by: str = "",
) -> str:
    payload: dict[str, Any] = {}
    for key in _RECORD_STR_KEYS:
        val = _str_field(record, key)
        payload[key] = val if val else None
    payload["delivered"] = bool(delivered)
    if delivered_by:
        payload["delivered_by"] = delivered_by
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=True) + "\n"


def _prune_state_dir(state_dir: Path) -> list[str]:
    """Prune hook state files and `.tmp.<digits>` files older than 7 days (never symlinks)."""
    warnings = prune_old_files(
        state_dir,
        max_age_days=PRUNE_MAX_AGE_DAYS,
        suffixes=_PRUNE_SUFFIXES,
    )
    cutoff = time.time() - (PRUNE_MAX_AGE_DAYS * 86400)
    try:
        entries = list(state_dir.iterdir())
    except OSError:
        return warnings

    for entry in entries:
        if not _TMP_FILE_RE.search(entry.name):
            continue
        try:
            st = os.lstat(entry)
        except OSError:
            continue
        if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
            continue
        if st.st_mtime < cutoff:
            try:
                os.unlink(entry)
            except FileNotFoundError:
                pass
            except OSError as exc:
                warnings.append(f"cannot unlink {entry}: {exc}")
    return warnings


def _read_record(
    state_dir: Path,
    safe_id: str,
    *,
    fresh_only: bool,
) -> dict[str, Any] | None:
    """Read `<state_dir>/<safe_id>.json` directly (PR #205 B-1: never follows external paths)."""
    rec_path = state_dir / f"{safe_id}.json"
    try:
        st = os.lstat(rec_path)
    except OSError:
        return None
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        return None
    if fresh_only and (time.time() - st.st_mtime) > STALE_SECONDS:
        return None

    try:
        raw_text = rec_path.read_text(encoding="utf-8", errors="replace")
        parsed = json.loads(raw_text)
    except (OSError, json.JSONDecodeError, ValueError):
        return None

    if not isinstance(parsed, dict):
        return None
    if _str_field(parsed, "session_id") != safe_id:
        return None
    if fresh_only and parsed.get("delivered") is True:
        return None
    return parsed


def _read_recent_delivery(
    state_dir: Path,
    safe_id: str,
    expected_by: str,
) -> dict[str, Any] | None:
    """Return `<id>.json` iff `expected_by` just delivered it within `POST_COMPACT_DEDUP_SECONDS`."""
    rec_path = state_dir / f"{safe_id}.json"
    try:
        st = os.lstat(rec_path)
    except OSError:
        return None
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        return None
    if (time.time() - st.st_mtime) > POST_COMPACT_DEDUP_SECONDS:
        return None

    try:
        raw_text = rec_path.read_text(encoding="utf-8", errors="replace")
        parsed = json.loads(raw_text)
    except (OSError, json.JSONDecodeError, ValueError):
        return None

    if not isinstance(parsed, dict):
        return None
    if _str_field(parsed, "session_id") != safe_id:
        return None
    if parsed.get("delivered") is True and parsed.get("delivered_by") == expected_by:
        return parsed
    return None


def _mark_delivered(
    state_dir: Path,
    safe_id: str,
    record: Mapping[str, Any],
    *,
    delivered_by: str = "",
) -> str | None:
    rec_path = state_dir / f"{safe_id}.json"
    try:
        write_atomic(
            rec_path,
            _serialize_record(record, delivered=True, delivered_by=delivered_by),
        )
    except OSError as exc:
        return f"compaction-handoff: cannot mark {rec_path} delivered: {exc}"
    return None


def _write_record(
    state_dir: Path,
    safe_id: str,
    harness_label: str,
    event: CanonicalEvent,
    written_by: str,
) -> tuple[dict[str, Any], list[str]]:
    """Snapshot `<id>.last-reply.txt` (if safe regular file), write `<id>.json`, and prune."""
    last_path = state_dir / f"{safe_id}.last-reply.txt"
    snap_path = state_dir / f"{safe_id}.precompact-reply.txt"
    snapshot = ""
    reply_saved_at = ""

    if _is_regular_non_symlink(last_path):
        try:
            st = os.lstat(last_path)
            reply_bytes = last_path.read_bytes()
            write_atomic(snap_path, reply_bytes)
            snapshot = str(snap_path)
            reply_saved_at = _utc_from_epoch(st.st_mtime)
        except OSError:
            snapshot = ""
            reply_saved_at = ""

    trigger = event.compact_trigger
    if not trigger and isinstance(event.raw, Mapping):
        for key in ("trigger", "source"):
            val = event.raw.get(key)
            if isinstance(val, str) and val:
                trigger = val
                break

    record: dict[str, Any] = {
        "session_id": safe_id,
        "harness": harness_label,
        "time": _utc_now(),
        "trigger": trigger,
        "transcript_path": event.transcript_path,
        "cwd": event.cwd,
        "snapshot": snapshot,
        "reply_saved_at": reply_saved_at,
        "written_by": written_by,
        "delivered": False,
    }
    write_atomic(state_dir / f"{safe_id}.json", _serialize_record(record, delivered=False))
    warnings = _prune_state_dir(state_dir)
    return record, warnings


def _summary_text(record: Mapping[str, Any]) -> str:
    """Build PreCompact plain-text summary instructions capped at 1,500 characters."""
    base = (
        "aitools compaction-handoff: the most recent handoff in this conversation "
        "(a reply written with the /handoff skill), every open session RFI "
        "(blocks headed 'RFI <sid4>-<n>'), the commander's latest orders and "
        "decisions in his exact words, and the work in flight (running delegates "
        "with names and ids, branches, PRs) are kept word for word in this summary."
    )
    snap = _str_field(record, "snapshot")
    tp = _str_field(record, "transcript_path")
    snap_part = f" The last assistant reply before this compaction is saved word for word in {snap}." if snap else ""
    tp_part = f" The transcript path of this session is {tp}." if tp else ""

    for candidate in (f"{base}{snap_part}{tp_part}", f"{base}{tp_part}", base):
        if len(candidate) <= SUMMARY_MAX_CHARS:
            return candidate
    return base[:SUMMARY_MAX_CHARS]


def _note_text(
    record: Mapping[str, Any] | None,
    event: CanonicalEvent,
    ctx: RuntimeContext,
    safe_id: str,
    harness_label: str,
    env: Mapping[str, str],
) -> str:
    """Build factual post-compaction note capped at 2,000 characters (facts, not commands)."""
    time_str = _str_field(record, "time") if record else ""
    trigger = _str_field(record, "trigger") if record else ""
    tp = _str_field(record, "transcript_path") if record else ""
    snap = _str_field(record, "snapshot") if record else ""
    saved = _str_field(record, "reply_saved_at") if record else ""

    if not tp:
        tp = event.transcript_path
    if snap and not _is_regular_non_symlink(Path(snap)):
        snap = ""

    if time_str:
        if trigger in ("manual", "auto"):
            how = f"{trigger} compaction"
        elif trigger:
            how = f"trigger: {trigger}"
        else:
            how = "trigger not recorded"
        when = f"This session's context was compacted at {time_str} ({how})."
    else:
        when = (
            "This session's context was compacted "
            f"(time and trigger not recorded; this note was written at {_utc_now()})."
        )

    s_snap = ""
    if snap:
        saved_part = f" (saved at {saved})" if saved else ""
        tail = "; Grok Build's compaction does not keep that reply." if harness_label == "grok" else "."
        s_snap = (
            " The last assistant reply before the compaction "
            "(where a /handoff is, if one was written) is saved word for word in "
            f"{snap}{saved_part}{tail}"
        )

    db_hint = ""
    if harness_label == "grok":
        grok_home_raw = env.get("GROK_HOME", "").strip()
        grok_home = Path(grok_home_raw) if grok_home_raw else ctx.home / ".grok"
        sqlite_path = grok_home / "agent-host" / "sessions" / safe_id / "session.sqlite"
        if sqlite_path.is_file():
            db_hint = f"; Grok Build stores this session in {sqlite_path}"

    if tp and Path(tp).exists():
        s_tp_short = f" The full session transcript is {tp}."
        s_tp_long = (
            f" The full session transcript is {tp} "
            f'(search it for a phrase; for Claude Code transcripts: '
            f'python3 ~/.aitools/bin/read-session.py "{tp}" --search "<phrase>").'
        )
    elif tp:
        s_tp_long = s_tp_short = (
            f" The session transcript path in the hook payload is {tp}, "
            f"but no file was there when this note was written{db_hint}."
        )
    else:
        s_tp_long = s_tp_short = f" The hook payload named no session transcript{db_hint}."

    skill_ref = ""
    for candidate_skill in (
        ctx.home / ".claude" / "skills" / "handoff" / "SKILL.md",
        ctx.home / ".agents" / "skills" / "handoff" / "SKILL.md",
        ctx.home / ".aitools" / "skills" / "handoff" / "SKILL.md",
    ):
        if candidate_skill.is_file():
            skill_ref = f" ({candidate_skill})"
            break
    s_handoff = (
        f" The /handoff skill{skill_ref}, section 'After /compact: the accepting agent', "
        "lists the steps to resume: find the handoff (the last reply before the compaction, "
        "if one was written), check it against the transcript when an action depends on its "
        "exact words, re-read from the transcript what the summary compressed, re-check what "
        "may have changed (missions, branches, PRs), and reprint every open session RFI."
    )

    head = f"[compaction-handoff] {when} The summary above is compressed and lossy."
    for candidate in (
        f"{head}{s_snap}{s_tp_long}{s_handoff}",
        f"{head}{s_snap}{s_tp_short}{s_handoff}",
    ):
        if len(candidate) <= NOTE_MAX_CHARS:
            return candidate

    short_full = f"{head}{s_snap}{s_tp_short}{s_handoff}"
    return short_full[: NOTE_MAX_CHARS - 3] + "..."


def _telemetry(native_event: str, harness_label: str) -> list[dict[str, Any]]:
    return [
        {
            "type": "hook_fire",
            "src": "chf",
            "d": {"event": native_event, "harness": harness_label},
        }
    ]


def _handle_stop(
    event: CanonicalEvent,
    safe_id: str,
    harness_label: str,
    tmp_root: Path | None,
) -> HookVerdict:
    if event.stop_reason not in ("", "end_turn"):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    subagent_ctx = event.subagent_context_type
    if not subagent_ctx and isinstance(event.raw, Mapping):
        subagent_ctx = _extract_raw_subagent_type(event.raw)
    if subagent_ctx:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    if not event.last_assistant_message:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    try:
        state_dir = ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
        write_atomic(state_dir / f"{safe_id}.last-reply.txt", event.last_assistant_message)
    except (PermissionError, OSError) as exc:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"compaction-handoff: Stop: {exc}"],
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context="",
        telemetry=_telemetry("Stop", harness_label),
    )


def _handle_pre_compact(
    event: CanonicalEvent,
    safe_id: str,
    harness_label: str,
    tmp_root: Path | None,
) -> HookVerdict:
    try:
        state_dir = ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
        record, warnings = _write_record(state_dir, safe_id, harness_label, event, "PreCompact")
    except (PermissionError, OSError) as exc:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"compaction-handoff: PreCompact: {exc}"],
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context=_summary_text(record),
        telemetry=_telemetry("PreCompact", harness_label),
        log_lines=warnings,
        metadata={"claude_style": "plain_stdout"},
    )


def _handle_post_compact(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    safe_id: str,
    harness_label: str,
    is_grok: bool,
    env: Mapping[str, str],
    tmp_root: Path | None,
) -> HookVerdict:
    if event.harness in ("codex", "opencode"):
        # Codex and OpenCode deliver the note on PostCompact itself. Only Codex
        # also fires SessionStart(source="compact"), so only Codex dedups.
        is_codex = event.harness == "codex"
        warnings: list[str] = []
        record: dict[str, Any] | None = None
        state_dir: Path | None = None
        try:
            state_dir = ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
            recent_ss = (
                _read_recent_delivery(state_dir, safe_id, "SessionStart")
                if is_codex
                else None
            )
            if recent_ss is not None:
                mark_err = _mark_delivered(
                    state_dir, safe_id, recent_ss, delivered_by="SessionStart+PostCompact"
                )
                if mark_err is not None:
                    warnings.append(mark_err)
                return HookVerdict(
                    hook_id=HOOK_ID,
                    action="allow",
                    mode="enforce",
                    context="",
                    log_lines=warnings,
                )
            record = _read_record(state_dir, safe_id, fresh_only=True)
            if record is None:
                record, prune_warns = _write_record(
                    state_dir, safe_id, harness_label, event, "PostCompact"
                )
                warnings.extend(prune_warns)
        except (PermissionError, OSError) as exc:
            warnings.append(f"compaction-handoff: PostCompact: {exc}")
            state_dir = None
            record = None

        note = _note_text(record, event, ctx, safe_id, harness_label, env)
        if state_dir is not None and record is not None:
            mark_err = _mark_delivered(
                state_dir,
                safe_id,
                record,
                delivered_by="PostCompact" if is_codex else "",
            )
            if mark_err is not None:
                warnings.append(mark_err)

        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            context=note,
            telemetry=_telemetry("PostCompact", harness_label),
            log_lines=warnings,
        )

    if not is_grok:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    warnings: list[str] = []
    try:
        state_dir = ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
        if _read_record(state_dir, safe_id, fresh_only=True) is None:
            _, prune_warns = _write_record(state_dir, safe_id, harness_label, event, "PostCompact")
            warnings.extend(prune_warns)

        delivered_path = state_dir / f"{safe_id}.delivered"
        if _lstat_exists(delivered_path):
            try:
                os.unlink(delivered_path)
            except FileNotFoundError:
                pass
            except OSError as exc:
                warnings.append(
                    f"compaction-handoff: PostCompact: cannot remove {delivered_path}: {exc}"
                )
                return HookVerdict(
                    hook_id=HOOK_ID,
                    action="allow",
                    mode="enforce",
                    log_lines=warnings,
                )

        pending_path = state_dir / f"{safe_id}.pending"
        write_atomic(pending_path, f"{state_dir / f'{safe_id}.json'}\n")
    except (PermissionError, OSError) as exc:
        warnings.append(f"compaction-handoff: PostCompact: {exc}")
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=warnings,
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context="",
        telemetry=_telemetry("PostCompact", harness_label),
        log_lines=warnings,
    )


def _handle_session_start(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    safe_id: str,
    harness_label: str,
    env: Mapping[str, str],
    tmp_root: Path | None,
) -> HookVerdict:
    if event.session_source != "compact":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    warnings: list[str] = []
    state_dir = state_dir_path(STATE_SUBDIR, tmp_root=tmp_root)
    safe = state_is_safe(state_dir)
    if not safe:
        if _lstat_exists(state_dir.parent) or _lstat_exists(state_dir):
            warnings.append(
                f"compaction-handoff: {state_dir} is unsafe (symlink, permissions, or wrong owner); "
                "ignoring saved compaction state"
            )

    if safe and event.harness == "codex":
        recent_pc = _read_recent_delivery(state_dir, safe_id, "PostCompact")
        if recent_pc is not None:
            mark_err = _mark_delivered(
                state_dir, safe_id, recent_pc, delivered_by="PostCompact+SessionStart"
            )
            if mark_err is not None:
                warnings.append(mark_err)
            return HookVerdict(
                hook_id=HOOK_ID,
                action="allow",
                mode="enforce",
                context="",
                log_lines=warnings,
            )

    record = _read_record(state_dir, safe_id, fresh_only=True) if safe else None
    note = _note_text(record, event, ctx, safe_id, harness_label, env)

    if safe:
        pending_path = state_dir / f"{safe_id}.pending"
        if _lstat_exists(pending_path):
            try:
                os.unlink(pending_path)
            except FileNotFoundError:
                pass
            except OSError as exc:
                warnings.append(f"compaction-handoff: cannot remove {pending_path}: {exc}")
        if record is not None:
            mark_err = _mark_delivered(
                state_dir,
                safe_id,
                record,
                delivered_by="SessionStart" if event.harness == "codex" else "",
            )
            if mark_err is not None:
                warnings.append(mark_err)

    if event.harness == "codex" and record is None:
        can_write_marker = safe or (
            not _lstat_exists(state_dir)
            and (not _lstat_exists(state_dir.parent) or dir_is_safe(state_dir.parent))
        )
        if can_write_marker:
            try:
                target_dir = state_dir if safe else ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
                marker_rec = {
                    "session_id": safe_id,
                    "harness": harness_label,
                    "time": _utc_now(),
                    "trigger": event.compact_trigger or event.session_source,
                    "transcript_path": event.transcript_path,
                    "cwd": event.cwd,
                    "snapshot": "",
                    "reply_saved_at": "",
                    "written_by": "SessionStart",
                }
                mark_err = _mark_delivered(
                    target_dir,
                    safe_id,
                    marker_rec,
                    delivered_by="SessionStart",
                )
                if mark_err is not None:
                    warnings.append(mark_err)
            except (PermissionError, OSError) as exc:
                warnings.append(f"compaction-handoff: SessionStart: {exc}")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context=note,
        telemetry=_telemetry("SessionStart", harness_label),
        log_lines=warnings,
        metadata={"claude_style": "additional_context"},
    )


def _handle_post_tool_use(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    safe_id: str,
    harness_label: str,
    is_grok: bool,
    env: Mapping[str, str],
    tmp_root: Path | None,
) -> HookVerdict:
    if not is_grok:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    state_dir = state_dir_path(STATE_SUBDIR, tmp_root=tmp_root)
    if not _lstat_exists(state_dir.parent) and not _lstat_exists(state_dir):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    if not state_is_safe(state_dir):
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[
                f"compaction-handoff: {state_dir} is unsafe (symlink, permissions, or wrong owner); "
                "skipping delivery"
            ],
        )

    pending_path = state_dir / f"{safe_id}.pending"
    if not _is_regular_non_symlink(pending_path):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # PR #205 B-1: NEVER read or follow any path planted inside `<id>.pending`;
    # always read `<state_dir>/<safe_id>.json` directly.
    record = _read_record(state_dir, safe_id, fresh_only=False)
    note = _note_text(record, event, ctx, safe_id, harness_label, env)

    warnings: list[str] = []
    delivered_path = state_dir / f"{safe_id}.delivered"
    try:
        claimed = claim_exclusive_marker(delivered_path)
    except OSError as exc:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"compaction-handoff: cannot create {delivered_path}: {exc}"],
        )

    if not claimed:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    if not _lstat_exists(pending_path):
        try:
            os.unlink(delivered_path)
        except OSError:
            pass
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    try:
        os.unlink(pending_path)
    except OSError as exc:
        # Keep `.delivered` in place so subsequent tool calls stay silent.
        warnings.append(
            f"compaction-handoff: cannot remove {pending_path} ({exc}); "
            f"{delivered_path} keeps the note from being printed again"
        )
    else:
        try:
            os.unlink(delivered_path)
        except OSError:
            pass

    if record is not None:
        mark_err = _mark_delivered(state_dir, safe_id, record)
        if mark_err is not None:
            warnings.append(mark_err)

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context=note,
        telemetry=_telemetry("PostToolUse", harness_label),
        log_lines=warnings,
    )


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Dispatch compaction handoff logic across its 5 lifecycle events (never blocks)."""
    env = _effective_env(config)
    raw_sid = event.session_id or env.get("GROK_SESSION_ID", "")
    safe_id = sanitize_token(raw_sid, default="")
    if not safe_id:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    tmp_root = _tmp_root_from_config(config)
    grok = _is_grok(event, env)
    harness_label = _harness_label(event, grok)

    if event.event == "stop":
        return _handle_stop(event, safe_id, harness_label, tmp_root)
    if event.event == "pre_compact":
        return _handle_pre_compact(event, safe_id, harness_label, tmp_root)
    if event.event == "post_compact":
        return _handle_post_compact(event, ctx, safe_id, harness_label, grok, env, tmp_root)
    if event.event == "session_start":
        return _handle_session_start(event, ctx, safe_id, harness_label, env, tmp_root)
    if event.event == "post_tool_use":
        return _handle_post_tool_use(event, ctx, safe_id, harness_label, grok, env, tmp_root)

    return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")


__all__ = ["HOOK_ID", "STATE_SUBDIR", "evaluate"]
