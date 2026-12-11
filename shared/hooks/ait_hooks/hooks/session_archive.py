"""ait_hooks.hooks.session_archive -- SessionEnd detached transcript archiver hook.

Intent:
    Purpose: Spawn ONLY the installed `~/.aitools/bin/ait-harvest.py archive`
    helper in a detached background process on `session_end` so transcript
    copying and dotprofile git commit/push never overrun a harness's SessionEnd
    grace window, closing issue #196 (never running `<project>/scripts/ait-harvest.py`),
    preserving PR #205's Grok child `SessionEnd` filter (`event.subagent_context_type`),
    and skipping immediately when `AITOOLS_DEPLOY_IN_PROGRESS` is set.
    Scope: `HOOK_ID`, `evaluate()`. NOT archival internals (`scripts/ait-harvest.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, resolve_installed_bin

HOOK_ID = "session-archive"
_DETACHED_PROCS: list[subprocess.Popen[Any]] = []


def _reap_detached() -> None:
    """Non-blocking reap of already-exited detached child handles."""
    alive: list[subprocess.Popen[Any]] = []
    for proc in _DETACHED_PROCS:
        if proc.poll() is None:
            alive.append(proc)
    _DETACHED_PROCS[:] = alive


def _build_child_env(ctx: RuntimeContext, config: Mapping[str, Any]) -> dict[str, str]:
    env: dict[str, str] = dict(os.environ)
    cfg_env = config.get("env")
    if isinstance(cfg_env, Mapping):
        for k, v in cfg_env.items():
            if isinstance(k, str) and isinstance(v, str):
                env[k] = v
    env["HOME"] = str(ctx.home)
    env["USERPROFILE"] = str(ctx.home)
    return env


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Spawn detached installed `~/.aitools/bin/ait-harvest.py archive` on SessionEnd."""
    if event.event != "session_end":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # PR #205 Grok Build subagent SessionEnd filter: skip child sessions immediately.
    if event.subagent_context_type:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    env = _build_child_env(ctx, config)
    if env.get("AITOOLS_DEPLOY_IN_PROGRESS", "").strip():
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # Security invariant (#196 / HAK-6): resolve ONLY from installed ctx.bin_root.
    helper = resolve_installed_bin("ait-harvest.py", ctx)
    if helper is None:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=["session-archive: ait-harvest.py not found in installed bin_root; transcript not archived"],
        )

    effective_cwd = event.cwd or (str(ctx.project_root) if ctx.project_root is not None else "")
    cmd: list[str] = [sys.executable, str(helper), "archive"]
    if event.session_id:
        cmd.extend(["--session", event.session_id])
    if effective_cwd:
        cmd.extend(["--cwd", effective_cwd])
    if event.transcript_path:
        cmd.extend(["--transcript", event.transcript_path])
    if event.harness == "cursor":
        cmd.extend(["--harness", "cursor"])

    cwd_str: str | None = None
    if effective_cwd and Path(effective_cwd).is_dir():
        cwd_str = effective_cwd
    elif ctx.project_root is not None and ctx.project_root.is_dir():
        cwd_str = str(ctx.project_root)

    popen_kwargs: dict[str, Any] = {
        "stdin": subprocess.DEVNULL,
        "stdout": subprocess.DEVNULL,
        "stderr": subprocess.DEVNULL,
        "cwd": cwd_str,
        "env": env,
        "close_fds": True,
    }
    if os.name == "nt":
        detached = getattr(subprocess, "DETACHED_PROCESS", 0)
        new_group = getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
        popen_kwargs["creationflags"] = detached | new_group
    else:
        popen_kwargs["start_new_session"] = True

    _reap_detached()
    try:
        proc = subprocess.Popen(cmd, **popen_kwargs)
        _DETACHED_PROCS.append(proc)
    except OSError as exc:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"session-archive: failed to spawn detached ait-harvest.py archive: {exc}"],
        )

    return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")


__all__ = ["HOOK_ID", "evaluate"]
