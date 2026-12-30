"""ait_hooks.hooks.harness_db_sessionend -- SessionEnd DB finalizer & Antigravity Stop checkpoint.

Intent:
    Purpose: Finalize the Harness SQLite DB on `session_end` using ONLY the
    installed `~/.aitools/bin/harness-db.py` (#196 / HAK-6), preserving PR #205's
    Grok child `SessionEnd` filter (`event.subagent_context_type`), resolving the
    target repository git root from `event.cwd` and running every `harness-db.py`
    subcommand (`session end`, `process-events`, `ship`, `export --format json`)
    with `cwd=str(project_root)` so DB lookup succeeds even when the hook process
    CWD is `/tmp` or a harness config dir (fixing O7 without passing flags
    rejected by `scripts/harness-db.py`'s argparse CLI). On Antigravity `stop`
    with `event.fully_idle is True`, runs a lightweight non-blocking
    `process-events --session <id>` checkpoint only (no `session end`, `ship`,
    or `export`), skipping cleanly without subprocess spawn or log noise when
    the session scratch directory, `events.jsonl`, or `.aitools/harness.db` is
    absent (e.g., resumed/branched Antigravity sessions without `SessionStart`).
    Scope: `HOOK_ID`, `evaluate()`. NOT SQLite schema or CLI (`scripts/harness-db.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, find_git_root, resolve_installed_bin

HOOK_ID = "harness-db-sessionend"

_SAFE_SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$", re.ASCII)
_DEFAULT_TIMEOUT_SEC = 15.0
_DEFAULT_CHECKPOINT_TIMEOUT_SEC = 5.0


def _safe_session_id(raw_id: str) -> str:
    """Return `raw_id` iff it is non-empty, not '.'/'..', and matches `[A-Za-z0-9._-]+`."""
    if not isinstance(raw_id, str) or not raw_id:
        return ""
    if raw_id in (".", ".."):
        return ""
    if not _SAFE_SESSION_ID_RE.fullmatch(raw_id):
        return ""
    return raw_id


def _resolve_project_root(event: CanonicalEvent, ctx: RuntimeContext) -> Path:
    """Resolve enclosing git root from `event.cwd` first, else `ctx.project_root`, else CWD.

    Fixes O7: harnesses such as Antigravity (`~/.gemini/config/`) and Cursor
    (`~/.cursor/`) spawn hooks outside the project directory; `harness-db.py`
    subcommands (`session end`, `process-events`, `ship`, `export`) locate
    `.aitools/` via `find_project_root()` from the subprocess working directory.
    """
    if event.cwd:
        git_root = find_git_root(event.cwd)
        if git_root is not None:
            return git_root
        cwd_path = Path(event.cwd)
        if cwd_path.is_dir():
            return cwd_path
    if ctx.project_root is not None:
        return ctx.project_root
    return Path.cwd()


def _build_child_env(ctx: RuntimeContext, config: Mapping[str, Any]) -> dict[str, str]:
    env: dict[str, str] = dict(os.environ)
    cfg_env = config.get("env")
    if isinstance(cfg_env, Mapping):
        for k, v in cfg_env.items():
            if isinstance(k, str) and isinstance(v, str):
                env[k] = v
    env["PYTHONUNBUFFERED"] = "1"
    env["HOME"] = str(ctx.home)
    env["USERPROFILE"] = str(ctx.home)
    return env


def _sqlite_available() -> bool:
    try:
        import sqlite3  # noqa: F401 -- verify sqlite3 availability in current Python
    except ImportError:
        return False
    return True


def _evaluate_session_end(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: Mapping[str, Any],
) -> HookVerdict:
    # PR #205 Grok Build subagent SessionEnd filter: skip child sessions immediately.
    if event.subagent_context_type:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    safe_id = _safe_session_id(event.session_id)
    if not safe_id:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # Security invariant (#196 / HAK-6): resolve ONLY from installed ctx.bin_root.
    helper = resolve_installed_bin("harness-db.py", ctx)
    if helper is None:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    if not _sqlite_available():
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=["harness-db-sessionend: Python sqlite3 module not available; skipping DB end"],
        )

    project_root = _resolve_project_root(event, ctx)
    run_cwd = str(project_root) if project_root.is_dir() else None
    child_env = _build_child_env(ctx, config)

    raw_timeout = config.get("timeout_sec", _DEFAULT_TIMEOUT_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
        else _DEFAULT_TIMEOUT_SEC
    )

    commands: list[tuple[str, list[str]]] = [
        ("session end", [sys.executable, str(helper), "session", "end", "--id", safe_id]),
        ("process-events", [sys.executable, str(helper), "process-events", "--session", safe_id]),
        ("ship", [sys.executable, str(helper), "ship"]),
        ("export", [sys.executable, str(helper), "export", "--format", "json", "--session", safe_id]),
    ]

    failed_steps: list[str] = []
    for step_name, cmd in commands:
        try:
            proc = subprocess.run(
                cmd,
                cwd=run_cwd,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout_sec,
                env=child_env,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired):
            failed_steps.append(step_name)
            continue

        if proc.returncode != 0:
            failed_steps.append(step_name)

    if not failed_steps:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            context=f"Harness DB: session {safe_id} ended, events processed, JSON exported",
        )

    failed_str = ", ".join(failed_steps)
    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context=f"Harness DB: session {safe_id} end incomplete (harness-db.py {failed_str} failed)",
        log_lines=[f"session {safe_id}: harness-db.py {failed_str} failed"],
    )


def _checkpoint_prereqs_ready(project_root: Path, safe_id: str) -> bool:
    """Return True iff `project_root` has a real session dir with `events.jsonl` and `.aitools/harness.db`.

    Mirrors `scripts/harness-db.py` `find_session_scratch_dir()` lookup order
    (full `session-<id>` first, else legacy `session-<id[:10]>`), skipping
    symlinks safely so resumed/branched Antigravity sessions without
    `SessionStart` skip cleanly with zero log noise and zero subprocess spawn.
    """
    try:
        if not project_root.is_dir():
            return False
        harness_db = project_root / ".aitools" / "harness.db"
        if harness_db.is_symlink() or not harness_db.is_file():
            return False

        scratch_root = project_root / ".scratch"
        if scratch_root.is_symlink() or not scratch_root.is_dir():
            return False

        candidates = [safe_id]
        legacy_prefix = safe_id[:10]
        if legacy_prefix and legacy_prefix != safe_id:
            candidates.append(legacy_prefix)

        session_dir: Path | None = None
        for name in candidates:
            cand = scratch_root / f"session-{name}"
            if not cand.is_symlink() and cand.is_dir():
                session_dir = cand
                break
        if session_dir is None:
            return False

        events_file = session_dir / "events.jsonl"
        return not events_file.is_symlink() and events_file.is_file()
    except OSError:
        return False


def _evaluate_antigravity_stop_checkpoint(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: Mapping[str, Any],
) -> HookVerdict:
    if event.harness not in ("antigravity", "opencode") or not event.fully_idle:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")
    if event.subagent_context_type:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    safe_id = _safe_session_id(event.session_id)
    if not safe_id:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    helper = resolve_installed_bin("harness-db.py", ctx)
    if helper is None or not _sqlite_available():
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    project_root = _resolve_project_root(event, ctx)
    if not _checkpoint_prereqs_ready(project_root, safe_id):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    run_cwd = str(project_root) if project_root.is_dir() else None
    child_env = _build_child_env(ctx, config)

    raw_timeout = config.get("checkpoint_timeout_sec", _DEFAULT_CHECKPOINT_TIMEOUT_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
        else _DEFAULT_CHECKPOINT_TIMEOUT_SEC
    )

    log_lines: list[str] = []
    try:
        proc = subprocess.run(
            [sys.executable, str(helper), "process-events", "--session", safe_id],
            cwd=run_cwd,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout_sec,
            env=child_env,
            check=False,
        )
        if proc.returncode != 0:
            err_lines = (proc.stderr or proc.stdout).strip().splitlines()
            detail = err_lines[0] if err_lines else f"exit {proc.returncode}"
            log_lines.append(
                f"checkpoint {safe_id}: harness-db.py process-events exited {proc.returncode}: {detail}"
            )
    except (OSError, subprocess.TimeoutExpired) as exc:
        log_lines.append(f"checkpoint {safe_id}: harness-db.py process-events failed: {exc}")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        log_lines=log_lines,
    )


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Finalize Harness DB on SessionEnd or run Antigravity idle Stop checkpoint."""
    if event.event == "session_end":
        return _evaluate_session_end(event, ctx, config)
    if event.event == "stop":
        return _evaluate_antigravity_stop_checkpoint(event, ctx, config)
    return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")


__all__ = ["HOOK_ID", "evaluate"]
