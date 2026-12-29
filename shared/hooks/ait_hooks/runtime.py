"""ait_hooks.runtime -- safe-by-default runtime services for harness-agnostic hooks.

Intent:
    Purpose: Provide shared runtime context, corrupt-stdin-resilient JSON
    parsing, installed-only binary resolution (closing #196), session-ID-first
    scratch resolution, UTC Z rotating file logging (5 MB x 5), atomic JSONL
    telemetry emission, atomic single-drain pending-context queueing, and
    per-harness mode lookup.
    Scope: RuntimeContext, resolve_home, build_runtime_context, find_git_root,
    parse_raw_stdin, resolve_installed_bin, resolve_session_dir,
    emit_telemetry, log_hook, enqueue_pending_context, drain_pending_context,
    and resolve_hook_mode. NOT event/verdict dataclasses (`ir.py`), temp state
    dirs (`state.py`), or harness adapters (`adapters/`).
    Audience: `shared/hooks/dispatch.py`, `registry.py`, adapters, hooks, tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import re
import time
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import IO, Any

from ait_hooks.ir import CanonicalEvent, Mode
from ait_hooks.state import sanitize_token

LOG_MAX_BYTES = 5 * 1024 * 1024
LOG_BACKUP_COUNT = 5
_SAFE_SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$", re.ASCII)
_VALID_LOG_LEVELS = frozenset({"info", "ok", "warn", "error", "detail"})


@dataclass
class RuntimeContext:
    """Resolved filesystem roots and session context for one hook dispatch."""

    harness: str
    home: Path
    hooks_root: Path
    bin_root: Path
    logs_root: Path
    project_root: Path | None = None
    session_dir: Path | None = None
    cwd: Path | None = None


def resolve_home(
    env: Mapping[str, str] | None = None,
    *,
    is_windows: bool | None = None,
) -> Path:
    """Resolve user home directory with platform-appropriate env precedence.

    On Windows (`is_windows=True` or `os.name == "nt"`), prefers `USERPROFILE`
    over `HOME` (matching `Path.home()` and `scripts/register-hooks.py`),
    avoiding Git Bash / MSYS `HOME` mismatches. On POSIX, prefers `HOME` over
    `USERPROFILE`. Skips empty/whitespace-only values and falls back to
    `Path.home()`.
    """
    environ = env if env is not None else os.environ
    win = (os.name == "nt") if is_windows is None else is_windows
    keys = ("USERPROFILE", "HOME") if win else ("HOME", "USERPROFILE")
    for key in keys:
        raw = environ.get(key)
        if isinstance(raw, str) and raw.strip():
            return Path(raw.strip())
    return Path.home()


def _resolve_existing_dir(raw: str | Path | None) -> Path | None:
    """Return resolved Path iff `raw` is non-empty and refers to an existing directory."""
    if raw is None:
        return None
    if isinstance(raw, str) and not raw.strip():
        return None
    try:
        candidate = Path(raw).resolve()
        if candidate.is_dir():
            return candidate
    except OSError:
        return None
    return None


def _utc_now() -> str:
    """Return current UTC timestamp in `YYYY-MM-DDTHH:MM:SSZ` format."""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def find_git_root(cwd: str | Path | None) -> Path | None:
    """Locate the enclosing git repository or worktree root without spawning git."""
    if not cwd:
        return None
    try:
        current = Path(cwd).resolve()
    except OSError:
        return None
    if current.is_file():
        current = current.parent

    for directory in (current, *current.parents):
        git_marker = directory / ".git"
        try:
            if git_marker.exists():
                return directory
        except OSError:
            return None
    return None


def build_runtime_context(
    harness: str,
    *,
    hooks_root: Path | None = None,
    cwd: str | Path | None = None,
    event: CanonicalEvent | None = None,
    env: Mapping[str, str] | None = None,
) -> RuntimeContext:
    """Construct a RuntimeContext from environment and optional CanonicalEvent."""
    environ = env if env is not None else os.environ
    home = resolve_home(environ)
    aitools_root = home / ".aitools"

    resolved_hooks_root = hooks_root if hooks_root is not None else aitools_root / "hooks"
    bin_root = aitools_root / "bin"
    log_dir_override = environ.get("AITOOLS_LOG_DIR", "").strip()
    logs_root = Path(log_dir_override) if log_dir_override else aitools_root / "logs"

    effective_cwd = cwd if cwd is not None else (event.cwd if event is not None and event.cwd else None)
    resolved_cwd = _resolve_existing_dir(effective_cwd)
    project_root = find_git_root(effective_cwd) if effective_cwd else None

    ctx = RuntimeContext(
        harness=harness,
        home=home,
        hooks_root=resolved_hooks_root,
        bin_root=bin_root,
        logs_root=logs_root,
        project_root=project_root,
        session_dir=None,
        cwd=resolved_cwd,
    )
    if event is not None:
        ctx.session_dir = resolve_session_dir(event, ctx)
    return ctx


def parse_raw_stdin(stream: IO[bytes] | IO[str]) -> tuple[dict[str, Any], str | None]:
    """Safely read and parse a JSON object from stdin without ever raising.

    - Empty or whitespace-only input returns `({}, None)`.
    - Non-UTF-8 bytes are decoded with `errors="replace"`.
    - Truncated JSON, syntax errors, or non-object JSON return `({}, error_str)`.
    """
    try:
        raw = stream.read()
    except OSError as exc:
        return {}, f"stdin read error: {exc}"

    if isinstance(raw, bytes):
        text = raw.decode("utf-8", errors="replace")
    else:
        text = raw

    stripped = text.strip()
    if not stripped:
        return {}, None

    try:
        parsed = json.loads(stripped)
    except (json.JSONDecodeError, ValueError) as exc:
        return {}, f"invalid JSON on stdin: {exc}"

    if not isinstance(parsed, dict):
        return {}, f"expected JSON object on stdin, got {type(parsed).__name__}"

    return parsed, None


def resolve_installed_bin(name: str, ctx: RuntimeContext) -> Path | None:
    """Resolve an installed helper exclusively from `ctx.bin_root`.

    Security invariant (#196 / HAK-6): NEVER resolves or executes
    `<project_root>/scripts/<name>` or any path outside `ctx.bin_root`.
    Rejects empty names, '.', '..', and any path separators.
    """
    if not isinstance(name, str) or not name:
        return None
    if "/" in name or "\\" in name or "\x00" in name:
        return None
    if name in (".", ".."):
        return None

    candidate_rel = Path(name)
    if candidate_rel.name != name or candidate_rel.parts != (name,):
        return None

    candidate = ctx.bin_root / name
    try:
        if candidate.is_file():
            return candidate
    except OSError:
        return None
    return None


def _is_within_dir(candidate: Path, root: Path) -> bool:
    """Return True if candidate resolves strictly inside root."""
    try:
        resolved_root = root.resolve()
        resolved_cand = candidate.resolve()
    except OSError:
        return False
    return resolved_cand != resolved_root and resolved_cand.is_relative_to(resolved_root)


def resolve_session_dir(event: CanonicalEvent, ctx: RuntimeContext) -> Path | None:
    """Resolve the session scratch directory using session-ID-first precedence.

    Base root resolution (Incident #71): uses `ctx.project_root` when inside a
    git repo, otherwise falls back to `ctx.cwd` (if an existing directory),
    else `Path(event.cwd)` (if non-empty and an existing directory), else `None`.

    1. When `event.session_id` is non-empty:
       - Reject any ID containing characters outside `[A-Za-z0-9._-]` or '.'/'..'.
       - Prefer `<root>/.scratch/session-<id>` if it exists, else reuse an
         existing legacy `<root>/.scratch/session-<id[:10]>` directory, else
         return `<root>/.scratch/session-<id>`.
       - Never falls back to `.scratch/.current-session`.
    2. When `event.session_id == ""`:
       - Read `<root>/.scratch/.current-session` if present and verify it
         resolves strictly inside `<root>/.scratch/`.
    """
    base_root: Path | None = ctx.project_root
    if base_root is None and ctx.cwd is not None:
        base_root = _resolve_existing_dir(ctx.cwd)
    if base_root is None and event.cwd:
        base_root = _resolve_existing_dir(event.cwd)
    if base_root is None:
        return None

    scratch_root = base_root / ".scratch"

    if event.session_id:
        sid = event.session_id
        if sid in (".", "..") or not _SAFE_SESSION_ID_RE.fullmatch(sid):
            return None

        full_dir = scratch_root / f"session-{sid}"
        if full_dir.is_symlink() or not _is_within_dir(full_dir, scratch_root):
            return None

        if full_dir.is_dir():
            return full_dir

        legacy_prefix = sanitize_token(sid[:10], default="")
        if legacy_prefix:
            legacy_dir = scratch_root / f"session-{legacy_prefix}"
            if (
                legacy_dir != full_dir
                and _is_within_dir(legacy_dir, scratch_root)
                and legacy_dir.is_dir()
                and not legacy_dir.is_symlink()
            ):
                return legacy_dir

        return full_dir

    pointer_file = scratch_root / ".current-session"
    try:
        if pointer_file.is_symlink() or not pointer_file.is_file():
            return None
        raw_target = pointer_file.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return None

    if not raw_target:
        return None

    target_path = Path(raw_target)
    if not target_path.is_absolute():
        target_path = scratch_root / target_path

    if target_path.is_symlink() or not _is_within_dir(target_path, scratch_root):
        return None

    return target_path


def _rotate_log_file(log_path: Path, max_bytes: int, backup_count: int) -> None:
    """Rotate `<name>.log` -> `.log.1` .. `.log.<backup_count>` when oversized."""
    if backup_count <= 0:
        return
    try:
        size = log_path.stat().st_size
    except OSError:
        return
    if size < max_bytes:
        return

    oldest = log_path.parent / f"{log_path.name}.{backup_count}"
    try:
        if oldest.exists():
            os.unlink(oldest)
    except OSError:
        pass

    for idx in range(backup_count - 1, 0, -1):
        src = log_path.parent / f"{log_path.name}.{idx}"
        dst = log_path.parent / f"{log_path.name}.{idx + 1}"
        if src.exists():
            try:
                os.replace(src, dst)
            except OSError:
                pass

    try:
        os.replace(log_path, log_path.parent / f"{log_path.name}.1")
    except OSError:
        pass


def log_hook(
    component: str,
    level: str,
    message: str,
    ctx: RuntimeContext,
    *,
    max_bytes: int = LOG_MAX_BYTES,
    backup_count: int = LOG_BACKUP_COUNT,
) -> None:
    """Append a UTC Z log line to `<logs_root>/<component>.log` with 5 MB x 5 rotation.

    Fail-safe: swallows OSError so a broken log path never breaks a hook.
    Format: `[YYYY-MM-DDTHH:MM:SSZ] [<component>] [<level>] <msg>` (UTF-8 LF).
    """
    safe_comp = sanitize_token(component, default="hook")
    lvl = level.strip().lower() if isinstance(level, str) else "info"
    if lvl not in _VALID_LOG_LEVELS:
        lvl = "info"
    clean_msg = str(message).replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
    line = f"[{_utc_now()}] [{safe_comp}] [{lvl}] {clean_msg}\n".encode("utf-8")

    try:
        ctx.logs_root.mkdir(parents=True, exist_ok=True)
        log_path = ctx.logs_root / f"{safe_comp}.log"
        _rotate_log_file(log_path, max_bytes, backup_count)
        with open(log_path, "ab") as handle:
            handle.write(line)
    except OSError:
        pass


def emit_telemetry(events: list[dict[str, Any]], ctx: RuntimeContext) -> None:
    """Atomically append telemetry records to `<session_dir>/events.jsonl`.

    Adds a UTC Z `t` timestamp to any record missing one. Swallows OSError
    after recording a warning in `hook-dispatch.log`.
    """
    if not events or ctx.session_dir is None:
        return

    now = _utc_now()
    encoded_lines: list[str] = []
    try:
        for ev in events:
            record = dict(ev)
            if "t" not in record or not record["t"]:
                record = {"t": now, **record}
            encoded_lines.append(json.dumps(record, separators=(",", ":"), ensure_ascii=False))
        payload = ("\n".join(encoded_lines) + "\n").encode("utf-8")
    except (TypeError, ValueError) as exc:
        log_hook("hook-dispatch", "warn", f"telemetry serialization failed: {exc}", ctx)
        return

    try:
        ctx.session_dir.mkdir(parents=True, exist_ok=True)
        events_path = ctx.session_dir / "events.jsonl"
        with open(events_path, "ab") as handle:
            handle.write(payload)
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"telemetry write failed: {exc}", ctx)


def _pending_context_dir(ctx: RuntimeContext, fallback_dir: Path | None) -> Path | None:
    return ctx.session_dir if ctx.session_dir is not None else fallback_dir


def enqueue_pending_context(
    text: str,
    ctx: RuntimeContext,
    fallback_dir: Path | None = None,
) -> None:
    """Append a pending context notice to `.pending-context.jsonl`."""
    if not text:
        return
    target_dir = _pending_context_dir(ctx, fallback_dir)
    if target_dir is None:
        return

    record = json.dumps({"t": _utc_now(), "text": text}, separators=(",", ":"), ensure_ascii=False)
    payload = (record + "\n").encode("utf-8")
    try:
        target_dir.mkdir(parents=True, exist_ok=True)
        queue_path = target_dir / ".pending-context.jsonl"
        with open(queue_path, "ab") as handle:
            handle.write(payload)
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"pending context enqueue failed: {exc}", ctx)


def drain_pending_context(
    ctx: RuntimeContext,
    fallback_dir: Path | None = None,
) -> list[str]:
    """Atomically rename, read, deduplicate (order-preserving), and unlink `.pending-context.jsonl`."""
    target_dir = _pending_context_dir(ctx, fallback_dir)
    if target_dir is None:
        return []

    queue_path = target_dir / ".pending-context.jsonl"
    drain_path = target_dir / f".pending-context.drain.{os.getpid()}.{time.time_ns()}.jsonl"

    try:
        os.replace(queue_path, drain_path)
    except FileNotFoundError:
        return []
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"pending context drain rename failed: {exc}", ctx)
        return []

    messages: list[str] = []
    seen: set[str] = set()
    try:
        raw_text = drain_path.read_text(encoding="utf-8", errors="replace")
        for raw_line in raw_text.splitlines():
            line = raw_line.strip()
            if not line:
                continue
            try:
                item = json.loads(line)
            except (json.JSONDecodeError, ValueError) as exc:
                log_hook("hook-dispatch", "warn", f"skipping corrupt pending context line: {exc}", ctx)
                continue
            text = item.get("text") if isinstance(item, dict) else None
            if isinstance(text, str) and text and text not in seen:
                seen.add(text)
                messages.append(text)
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"pending context drain read failed: {exc}", ctx)
    finally:
        try:
            os.unlink(drain_path)
        except OSError:
            pass

    return messages


def resolve_hook_mode(
    entry: Mapping[str, Any],
    harness: str,
    default: Mode = "observe",
) -> Mode:
    """Resolve effective hook mode (`enforce` | `observe`) for a manifest entry and harness."""
    mode_cfg = entry.get("mode")
    if isinstance(mode_cfg, str) and mode_cfg in ("enforce", "observe"):
        return mode_cfg  # type: ignore[return-value]
    if isinstance(mode_cfg, Mapping):
        per_harness = mode_cfg.get(harness)
        if isinstance(per_harness, str) and per_harness in ("enforce", "observe"):
            return per_harness  # type: ignore[return-value]
        fallback = mode_cfg.get("default")
        if isinstance(fallback, str) and fallback in ("enforce", "observe"):
            return fallback  # type: ignore[return-value]
    return default
