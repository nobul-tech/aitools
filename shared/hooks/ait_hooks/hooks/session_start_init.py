"""ait_hooks.hooks.session_start_init -- consolidated SessionStart initializer.

Intent:
    Purpose: Consolidate legacy `scratch-init.sh` and `harness-db-sessionstart.sh`
    into one cross-platform Python evaluator: create/reuse the session scratch
    directory (with `mktemp` fallback on unsafe/empty IDs), count stale scratch
    directories (>24h) without deleting them, discover the newest dated handoff
    in `.aitools/channel/handoffs/*.md`, write `.scratch/.current-session` ONLY
    for `claude-code` during strangler-fig transition (preventing Antigravity
    and Cursor from clobbering live Claude Code sessions), register the session
    in the harness SQLite DB ONCE via installed `~/.aitools/bin/harness-db.py`
    only (#196), emit the Session Commander identity and scratch directory lines,
    and provide a decoupled `#195` `session_source == "compact"` verification
    slot without duplicating `compaction_handoff.py` state logic.
    Scope: `HOOK_ID`, `evaluate()`. NOT compaction state management
    (`compaction_handoff.py`), dashboard launch (`dashboard_serve.py`), or
    orphan harvest catch-up (`session_catchup.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import stat
import subprocess
import sys
import tempfile
import time
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, find_git_root, resolve_installed_bin

HOOK_ID = "session-start-init"

_SAFE_SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$", re.ASCII)
_DATED_HANDOFF_RE = re.compile(r"^(\d{4}-\d{2}-\d{2})")
_STALE_DIR_AGE_SECONDS = 24 * 60 * 60
_HARNESS_DB_TIMEOUT_SEC = 15.0
_DEFAULT_COMPACT_VERIFICATION_NOTE = (
    "Post-compaction verification (#195): verify active rules, orders, and open session RFIs before acting."
)


def _resolve_project_root(event: CanonicalEvent, ctx: RuntimeContext) -> Path:
    """Resolve the enclosing git root, else `event.cwd`, else current directory."""
    if ctx.project_root is not None:
        return ctx.project_root
    if event.cwd:
        git_root = find_git_root(event.cwd)
        if git_root is not None:
            return git_root
        return Path(event.cwd)
    return Path.cwd()


def _safe_session_id(raw_id: str) -> str:
    """Return `raw_id` iff it is non-empty, not '.'/'..', and matches `[A-Za-z0-9._-]+`."""
    if not isinstance(raw_id, str) or not raw_id:
        return ""
    if raw_id in (".", ".."):
        return ""
    if not _SAFE_SESSION_ID_RE.fullmatch(raw_id):
        return ""
    return raw_id


def _count_stale_scratch_dirs(scratch_root: Path) -> int:
    """Count top-level non-symlink `session-*` directories older than 24 hours."""
    if not scratch_root.is_dir():
        return 0
    cutoff = time.time() - _STALE_DIR_AGE_SECONDS
    stale = 0
    try:
        entries = list(scratch_root.iterdir())
    except OSError:
        return 0

    for entry in entries:
        if not entry.name.startswith("session-"):
            continue
        try:
            st = os.lstat(entry)
        except OSError:
            continue
        if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
            continue
        if st.st_mtime < cutoff:
            stale += 1
    return stale


def _ensure_session_dir(scratch_root: Path, safe_id: str) -> Path:
    """Create or reuse `.scratch/session-<safe_id>` (or legacy 10-char dir), else `mktemp`."""
    scratch_root.mkdir(parents=True, exist_ok=True)

    if safe_id:
        full_dir = scratch_root / f"session-{safe_id}"
        legacy_prefix = safe_id[:10]
        legacy_dir = scratch_root / f"session-{legacy_prefix}"

        chosen = full_dir
        if (
            not full_dir.is_dir()
            and legacy_dir != full_dir
            and legacy_dir.is_dir()
            and not legacy_dir.is_symlink()
        ):
            chosen = legacy_dir

        if chosen.is_symlink():
            return Path(tempfile.mkdtemp(prefix="session-", dir=str(scratch_root)))

        chosen.mkdir(parents=True, exist_ok=True)
        return chosen

    return Path(tempfile.mkdtemp(prefix="session-", dir=str(scratch_root)))


def _write_current_session_pointer(scratch_root: Path, session_dir: Path) -> str | None:
    """Write `.scratch/.current-session` for Claude Code; refuse symlinks."""
    ptr = scratch_root / ".current-session"
    try:
        try:
            st = os.lstat(ptr)
        except FileNotFoundError:
            st = None
        if st is not None and stat.S_ISLNK(st.st_mode):
            return f"refusing to write symlink pointer {ptr}"
        ptr.write_bytes(str(session_dir).encode("utf-8"))
    except OSError as exc:
        return f"failed to write {ptr}: {exc}"
    return None


def _discover_latest_handoff(project_root: Path) -> str | None:
    """Return the announcement line for the newest dated `*.md` in `.aitools/channel/handoffs/`."""
    handoffs_dir = project_root / ".aitools" / "channel" / "handoffs"
    if not handoffs_dir.is_dir():
        return None

    try:
        entries = sorted(handoffs_dir.iterdir(), key=lambda p: p.name)
    except OSError:
        return None

    handoff_count = 0
    latest_name = ""
    latest_key = ""

    for entry in entries:
        if not entry.name.endswith(".md"):
            continue
        try:
            if not entry.is_file():
                continue
        except OSError:
            continue
        handoff_count += 1
        match = _DATED_HANDOFF_RE.match(entry.name)
        key = match.group(1) if match else "0000-00-00"
        if not latest_name or key >= latest_key:
            latest_name = entry.name
            latest_key = key

    if handoff_count > 0:
        return f"Handoff available: {latest_name} ({handoff_count} total in {handoffs_dir})"
    return None


def _run_harness_db_once(
    safe_id: str,
    project_root: Path,
    ctx: RuntimeContext,
    config: Mapping[str, Any],
) -> tuple[list[str], list[str]]:
    """Run installed `~/.aitools/bin/harness-db.py` `init` + `session start` once."""
    lines: list[str] = []
    warnings: list[str] = []

    helper = resolve_installed_bin("harness-db.py", ctx)
    if helper is None:
        return lines, warnings

    try:
        import sqlite3  # noqa: F401 -- verify sqlite3 availability in current Python
    except ImportError:
        lines.append("harness-db: Python sqlite3 module not available, skipping DB init")
        return lines, warnings

    raw_timeout = config.get("harness_db_timeout_sec", _HARNESS_DB_TIMEOUT_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
        else _HARNESS_DB_TIMEOUT_SEC
    )

    child_env = dict(os.environ)
    cfg_env = config.get("env")
    if isinstance(cfg_env, Mapping):
        for k, v in cfg_env.items():
            if isinstance(k, str) and isinstance(v, str):
                child_env[k] = v
    child_env["PYTHONUNBUFFERED"] = "1"
    child_env["HOME"] = str(ctx.home)
    child_env["USERPROFILE"] = str(ctx.home)

    failed_steps: list[str] = []
    commands: list[tuple[str, list[str]]] = [
        ("init", [sys.executable, str(helper), "init"]),
        (
            "session start",
            [
                sys.executable,
                str(helper),
                "session",
                "start",
                "--id",
                safe_id,
                "--project-dir",
                str(project_root),
            ],
        ),
    ]

    for step_name, cmd in commands:
        try:
            proc = subprocess.run(
                cmd,
                cwd=str(project_root) if project_root.is_dir() else None,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout_sec,
                env=child_env,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired) as exc:
            failed_steps.append(step_name)
            msg = f"harness-db.py {step_name} error: {exc}"
            lines.append(msg)
            warnings.append(msg)
            continue

        out = proc.stdout.rstrip("\r\n")
        if out:
            lines.append(out)
        if proc.returncode != 0:
            failed_steps.append(step_name)

    if not failed_steps:
        lines.append(f"Harness DB: session {safe_id} registered")
    else:
        failed_str = ", ".join(failed_steps)
        lines.append(
            f"Harness DB: session {safe_id} NOT registered "
            f"(harness-db.py {failed_str} failed; the cause is in the harness-db.py output above)"
        )

    return lines, warnings


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Initialize session scratch dir, announce handoffs, and register Harness DB once."""
    if event.event != "session_start":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    project_root = _resolve_project_root(event, ctx)
    scratch_root = project_root / ".scratch"
    safe_id = _safe_session_id(event.session_id)

    output_lines: list[str] = []
    log_lines: list[str] = []
    metadata: dict[str, Any] = {}

    # 1. Count stale session dirs (>24h) before creating the current session dir
    stale_count = _count_stale_scratch_dirs(scratch_root)
    if stale_count > 0:
        output_lines.append(
            f"Stale scratch dirs: {stale_count} (older than 24h, run cleanup manually)"
        )

    # 2. Create or reuse session scratch directory
    session_dir: Path | None = None
    try:
        session_dir = _ensure_session_dir(scratch_root, safe_id)
        ctx.session_dir = session_dir
    except OSError as exc:
        log_lines.append(f"session-start-init: cannot create scratch dir in {scratch_root}: {exc}")

    # 3. Write .scratch/.current-session ONLY for claude-code (never Antigravity/Cursor)
    if session_dir is not None and event.harness == "claude-code":
        ptr_err = _write_current_session_pointer(scratch_root, session_dir)
        if ptr_err is not None:
            log_lines.append(f"session-start-init: {ptr_err}")

    # 4. Discover latest dated handoff
    handoff_line = _discover_latest_handoff(project_root)
    if handoff_line is not None:
        output_lines.append(handoff_line)

    # 5. Register session in Harness SQLite DB ONCE (installed ~/.aitools/bin only)
    if safe_id:
        db_lines, db_warnings = _run_harness_db_once(safe_id, project_root, ctx, config)
        output_lines.extend(db_lines)
        log_lines.extend(db_warnings)

    # 6. Decoupled #195 compact verification slot (zero compaction state coupling)
    if event.session_source == "compact":
        metadata["session_source"] = "compact"
        metadata["compact_verification_slot"] = True
        raw_prompt = config.get("compact_verification_prompt")
        compact_note = (
            raw_prompt.strip()
            if isinstance(raw_prompt, str) and raw_prompt.strip()
            else _DEFAULT_COMPACT_VERIFICATION_NOTE
        )
        output_lines.append(compact_note)

    # 7. Session Commander identity line + final Session scratch directory line
    if safe_id:
        output_lines.append(f"This is Session Commander {safe_id[:10]}.")
    if session_dir is not None:
        output_lines.append(f"Session scratch directory: {session_dir}")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context="\n".join(output_lines),
        log_lines=log_lines,
        metadata=metadata,
    )


__all__ = ["HOOK_ID", "evaluate"]
