"""ait_hooks.hooks.command_channel_stop -- Stop hook polling session DB for commander directives.

Intent:
    Purpose: Poll `<project>/.aitools/sessions/<id[:10]>.db` at turn-end Stop
    events for pending `commander_directives` (and fallback `commander_feedback`
    with `status='submitted'`), mark them `acknowledged` atomically, and return
    `HookVerdict(action="continue", reason=...)` so every harness injects the
    directives into the active agent (`exit 2 + stderr` on Claude Code,
    `{"decision":"continue"}` on Antigravity, `{"followup_message":...}` on
    Cursor). Preserves PR #205's Grok session-end Stop filter
    (`event.stop_reason not in ("", "end_turn")`) and continuation loop guard
    (`event.continuation_active is True`).
    Scope: `HOOK_ID`, `evaluate()`. NOT SQLite schema (`scripts/harness-db.py`)
    or adapter wire formatting (`ait_hooks/adapters/`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import re
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, find_git_root

HOOK_ID = "command-channel-stop"

_SAFE_SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$", re.ASCII)
_ALLOWED_STOP_REASONS = frozenset({"", "end_turn"})
_SQLITE_TIMEOUT_SEC = 2.0


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _safe_session_id(raw_id: str) -> str:
    if not isinstance(raw_id, str) or not raw_id:
        return ""
    if raw_id in (".", "..") or not _SAFE_SESSION_ID_RE.fullmatch(raw_id):
        return ""
    return raw_id


def _resolve_project_root(event: CanonicalEvent, ctx: RuntimeContext) -> Path | None:
    if ctx.project_root is not None:
        return ctx.project_root
    if event.cwd:
        git_root = find_git_root(event.cwd)
        if git_root is not None:
            return git_root
        try:
            current = Path(event.cwd).resolve()
        except OSError:
            return None
        for _ in range(5):
            if (current / ".aitools").is_dir():
                return current
            if current.parent == current:
                break
            current = current.parent
    return None


def _is_missing_table_error(exc: sqlite3.Error) -> bool:
    return "no such table" in str(exc).lower()


def _format_directives(pending: list[str]) -> str:
    lines = ["=== COMMANDER DIRECTIVE(S) ==="]
    for item in pending:
        lines.append(f"  {item}")
    lines.append("=== END DIRECTIVES -- Address these before continuing ===")
    return "\n".join(lines)


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Poll the session SQLite DB for pending directives and request continuation."""
    del config  # No per-hook config overrides required.

    if event.event != "stop":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # PR #205 Grok Build session-end filter & continuation loop guard.
    if event.stop_reason not in _ALLOWED_STOP_REASONS or event.continuation_active:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    safe_id = _safe_session_id(event.session_id)
    if not safe_id:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    project_root = _resolve_project_root(event, ctx)
    if project_root is None:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    session_db = project_root / ".aitools" / "sessions" / f"{safe_id[:10]}.db"
    if not session_db.is_file():
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    try:
        db_uri = f"{session_db.resolve().as_uri()}?mode=rw"
    except OSError as exc:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"command-channel-stop: cannot resolve DB URI for {session_db}: {exc}"],
        )

    pending: list[str] = []
    log_lines: list[str] = []
    now = _utc_now()
    conn: sqlite3.Connection | None = None

    try:
        conn = sqlite3.connect(db_uri, uri=True, timeout=_SQLITE_TIMEOUT_SEC)
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA synchronous=NORMAL")
        conn.execute("PRAGMA busy_timeout=2000")
        conn.row_factory = sqlite3.Row

        try:
            rows = conn.execute(
                "SELECT directive_id, directive_type, priority, message, target "
                "FROM commander_directives WHERE status = 'pending' ORDER BY created_at"
            ).fetchall()
            for row in rows:
                priority = str(row["priority"] or "")
                prefix = (
                    "[FLASH] "
                    if priority == "flash"
                    else "[PRIORITY] "
                    if priority == "priority"
                    else ""
                )
                dtype = str(row["directive_type"] or "").upper()
                msg = str(row["message"] or "")
                target = f" (re: {row['target']})" if row["target"] else ""
                pending.append(f"{prefix}{dtype}{target}: {msg}")
                conn.execute(
                    "UPDATE commander_directives SET status = 'acknowledged', acknowledged_at = ? "
                    "WHERE directive_id = ?",
                    (now, row["directive_id"]),
                )
        except sqlite3.OperationalError as exc:
            if not _is_missing_table_error(exc):
                raise

        try:
            rows = conn.execute(
                "SELECT feedback_id, feedback_type, message, target "
                "FROM commander_feedback WHERE status = 'submitted' ORDER BY created_at"
            ).fetchall()
            for row in rows:
                ftype = str(row["feedback_type"] or "").upper()
                msg = str(row["message"] or "")
                target = f" (re: {row['target']})" if row["target"] else ""
                pending.append(f"{ftype}{target}: {msg}")
                conn.execute(
                    "UPDATE commander_feedback SET status = 'acknowledged', acknowledged_at = ? "
                    "WHERE feedback_id = ?",
                    (now, row["feedback_id"]),
                )
        except sqlite3.OperationalError as exc:
            if not _is_missing_table_error(exc):
                raise

        if pending:
            conn.commit()
    except sqlite3.Error as exc:
        log_lines.append(f"command-channel-stop: SQLite error on {session_db.name}: {exc}")
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=log_lines,
        )
    finally:
        if conn is not None:
            conn.close()

    if not pending:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce", log_lines=log_lines)

    return HookVerdict(
        hook_id=HOOK_ID,
        action="continue",
        mode="enforce",
        reason=_format_directives(pending),
        telemetry=[{"type": "command_channel", "src": "ccs", "d": {"count": len(pending)}}],
        log_lines=log_lines,
    )


__all__ = ["HOOK_ID", "evaluate"]
