"""ait_hooks.hooks.session_catchup -- SessionStart orphan harvest/archive catch-up hook.

Intent:
    Purpose: Invoke ONLY the installed `~/.aitools/bin/ait-harvest.py` helper
    (`catchup --deadline 10`) on SessionStart so orphaned transcripts and scratch
    directories from crashed sessions are recovered safely, closing issue #196
    (never executing `<project_root>/scripts/ait-harvest.py`) and skipping
    immediately when `AITOOLS_DEPLOY_IN_PROGRESS` is set.
    Scope: `HOOK_ID`, `evaluate()`. NOT harvesting internals (`scripts/ait-harvest.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, resolve_installed_bin

HOOK_ID = "session-catchup"
_DEFAULT_DEADLINE_SEC = 10
_DEFAULT_TIMEOUT_BUFFER_SEC = 10.0


def _build_stdin_payload(event: CanonicalEvent) -> str:
    payload: dict[str, Any] = dict(event.raw) if isinstance(event.raw, Mapping) else {}
    if event.session_id and not payload.get("session_id"):
        payload["session_id"] = event.session_id
    if event.cwd and not payload.get("cwd"):
        payload["cwd"] = event.cwd
    if not payload.get("harness"):
        payload["harness"] = event.harness
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False)


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Run installed `~/.aitools/bin/ait-harvest.py catchup --deadline 10`."""
    if event.event != "session_start":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    env: dict[str, str] = dict(os.environ)
    cfg_env = config.get("env")
    if isinstance(cfg_env, Mapping):
        for k, v in cfg_env.items():
            if isinstance(k, str) and isinstance(v, str):
                env[k] = v

    if env.get("AITOOLS_DEPLOY_IN_PROGRESS", "").strip():
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # Security invariant (#196 / HAK-6): resolve ONLY from installed ctx.bin_root.
    helper = resolve_installed_bin("ait-harvest.py", ctx)
    if helper is None:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=["session-catchup: ait-harvest.py not found in installed bin_root; catchup skipped"],
        )

    raw_deadline = config.get("deadline", _DEFAULT_DEADLINE_SEC)
    deadline = (
        int(raw_deadline)
        if isinstance(raw_deadline, int) and not isinstance(raw_deadline, bool) and raw_deadline > 0
        else _DEFAULT_DEADLINE_SEC
    )
    raw_timeout = config.get("timeout_sec", float(deadline) + _DEFAULT_TIMEOUT_BUFFER_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
        else float(deadline) + _DEFAULT_TIMEOUT_BUFFER_SEC
    )

    env["HOME"] = str(ctx.home)
    env["USERPROFILE"] = str(ctx.home)

    cwd_str: str | None = None
    if event.cwd and Path(event.cwd).is_dir():
        cwd_str = event.cwd
    elif ctx.project_root is not None and ctx.project_root.is_dir():
        cwd_str = str(ctx.project_root)

    try:
        proc = subprocess.run(
            [sys.executable, str(helper), "catchup", "--deadline", str(deadline)],
            input=_build_stdin_payload(event),
            cwd=cwd_str,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout_sec,
            env=env,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"session-catchup: ait-harvest.py catchup failed: {exc}"],
        )

    log_lines: list[str] = []
    if proc.returncode != 0:
        err_lines = (proc.stderr or proc.stdout).strip().splitlines()
        detail = err_lines[0] if err_lines else f"exit {proc.returncode}"
        log_lines.append(f"session-catchup: ait-harvest.py catchup exited {proc.returncode}: {detail}")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context=proc.stdout.strip(),
        log_lines=log_lines,
    )


__all__ = ["HOOK_ID", "evaluate"]
