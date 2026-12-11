"""ait_hooks.hooks.intelligence_stop -- Stop hook for turn-end intelligence carry-forward.

Intent:
    Purpose: At each turn-end Stop event, tail-parse the session transcript via
    `ait_hooks.lib.transcript_parsers` (Claude Code or Antigravity JSONL),
    query `<project>/.aitools/sessions/<id[:10]>.db` read-only (`mode=ro`) for
    new `observations`, `decisions`, and `deviations` recorded since
    `.intelligence-last-check`, advance the marker timestamp, emit
    `intelligence_stop` telemetry, and return `HookVerdict(action="continue",
    reason="[INTEL] ...")` when new intelligence exists. Preserves PR #205's
    Grok session-end Stop filter (`event.stop_reason not in ("", "end_turn")`)
    and continuation loop guard (`event.continuation_active is True`).
    Scope: `HOOK_ID`, `format_intel_block`, `evaluate()`. NOT transcript parser
    internals (`ait_hooks/lib/transcript_parsers.py`) or SQLite schema
    (`scripts/harness-db.py`).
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
from ait_hooks.lib.transcript_parsers import get_transcript_parser
from ait_hooks.runtime import RuntimeContext, find_git_root

HOOK_ID = "intelligence-stop"

_SAFE_SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$", re.ASCII)
_ALLOWED_STOP_REASONS = frozenset({"", "end_turn"})
_EPOCH_TS = "1970-01-01T00:00:00Z"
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
        cwd_path = Path(event.cwd)
        if cwd_path.is_dir():
            return cwd_path
    return None


def _resolve_session_dir(safe_id: str, project_root: Path, ctx: RuntimeContext) -> Path:
    if ctx.session_dir is not None:
        return ctx.session_dir
    scratch_root = project_root / ".scratch"
    full_dir = scratch_root / f"session-{safe_id}"
    if full_dir.is_dir():
        return full_dir
    prefix_dir = scratch_root / f"session-{safe_id[:10]}"
    if prefix_dir.is_dir():
        return prefix_dir
    return full_dir


def _read_marker(marker_path: Path) -> str:
    try:
        if marker_path.is_file():
            ts = marker_path.read_text(encoding="utf-8", errors="replace").strip()
            if ts:
                return ts
    except OSError:
        pass
    return _EPOCH_TS


def _write_marker(marker_path: Path, ts: str, log_lines: list[str]) -> None:
    if not marker_path.parent.is_dir():
        return
    try:
        marker_path.write_text(ts, encoding="utf-8", newline="\n")
    except OSError as exc:
        log_lines.append(f"intelligence-stop: failed writing marker {marker_path.name}: {exc}")


def _is_missing_table_error(exc: sqlite3.Error) -> bool:
    return "no such table" in str(exc).lower()


def _query_new_intelligence(
    session_db: Path,
    last_check_ts: str,
    log_lines: list[str],
) -> tuple[list[dict[str, str]], bool]:
    items: list[dict[str, str]] = []
    if not session_db.is_file():
        return items, True

    try:
        db_uri = f"{session_db.resolve().as_uri()}?mode=ro"
    except OSError as exc:
        log_lines.append(f"intelligence-stop: cannot resolve DB URI for {session_db}: {exc}")
        return items, False

    conn: sqlite3.Connection | None = None
    try:
        conn = sqlite3.connect(db_uri, uri=True, timeout=_SQLITE_TIMEOUT_SEC)
        conn.execute("PRAGMA busy_timeout=2000")
        conn.row_factory = sqlite3.Row

        try:
            rows = conn.execute(
                "SELECT observation_id, category, text "
                "FROM observations WHERE created_at > ? ORDER BY created_at",
                (last_check_ts,),
            ).fetchall()
            for row in rows:
                items.append(
                    {
                        "category": str(row["category"] or "observation"),
                        "id": f"obs-{row['observation_id']}",
                        "content": str(row["text"] or ""),
                    }
                )
        except sqlite3.OperationalError as exc:
            if not _is_missing_table_error(exc):
                raise

        try:
            rows = conn.execute(
                "SELECT decision_id, title "
                "FROM decisions WHERE decided_at > ? ORDER BY decided_at",
                (last_check_ts,),
            ).fetchall()
            for row in rows:
                items.append(
                    {
                        "category": "decision",
                        "id": str(row["decision_id"] or ""),
                        "content": str(row["title"] or ""),
                    }
                )
        except sqlite3.OperationalError as exc:
            if not _is_missing_table_error(exc):
                raise

        try:
            rows = conn.execute(
                "SELECT deviation_id, description "
                "FROM deviations WHERE created_at > ? ORDER BY created_at",
                (last_check_ts,),
            ).fetchall()
            for row in rows:
                items.append(
                    {
                        "category": "deviation",
                        "id": f"dev-{row['deviation_id']}",
                        "content": str(row["description"] or ""),
                    }
                )
        except sqlite3.OperationalError as exc:
            if not _is_missing_table_error(exc):
                raise
    except sqlite3.Error as exc:
        log_lines.append(f"intelligence-stop: SQLite read error on {session_db.name}: {exc}")
        return [], False
    finally:
        if conn is not None:
            conn.close()

    return items, True


def format_intel_block(items: list[dict[str, str]]) -> str:
    """Format new session intelligence items using the legacy `[INTEL]` header layout."""
    if not items:
        return ""

    counts: dict[str, int] = {}
    for item in items:
        cat = item["category"]
        counts[cat] = counts.get(cat, 0) + 1

    header = ", ".join(f"{count} {cat}" for cat, count in counts.items())
    lines = [f"[INTEL] {header} since last check:"]
    for item in items:
        lines.append(f"  {item['id']}: {item['content']}")
    return "\n".join(lines)


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Tail-parse transcript, query new session DB intelligence, and inject if present."""
    del config  # Context warnings remain intentionally inert (see legacy intelligence-stop.py).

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

    session_dir = _resolve_session_dir(safe_id, project_root, ctx)
    marker_path = session_dir / ".intelligence-last-check"
    session_db = project_root / ".aitools" / "sessions" / f"{safe_id[:10]}.db"

    log_lines: list[str] = []

    metrics: dict[str, Any] = {}
    if event.transcript_path:
        parser = get_transcript_parser(event.harness)
        summary = parser.parse_tail(event.transcript_path)
        metrics = summary.to_metrics_dict()

    last_check_ts = _read_marker(marker_path)
    now_ts = _utc_now()
    intel_items, db_ok = _query_new_intelligence(session_db, last_check_ts, log_lines)
    if db_ok:
        _write_marker(marker_path, now_ts, log_lines)

    telemetry: list[dict[str, Any]] = []
    if metrics or intel_items:
        telemetry.append(
            {
                "type": "intelligence_stop",
                "src": "intelligence-stop",
                "d": {
                    "context_pct": metrics.get("context_pct", 0),
                    "context_used": metrics.get("context_used", 0),
                    "agentic_turns": metrics.get("agentic_turns", 0),
                    "tool_uses": metrics.get("tool_uses", 0),
                    "intel_count": len(intel_items),
                },
            }
        )

    intel_block = format_intel_block(intel_items)
    if intel_block:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="continue",
            mode="enforce",
            reason=intel_block,
            telemetry=telemetry,
            log_lines=log_lines,
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        telemetry=telemetry,
        log_lines=log_lines,
    )


__all__ = ["HOOK_ID", "evaluate", "format_intel_block"]
