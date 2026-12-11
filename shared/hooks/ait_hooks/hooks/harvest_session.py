"""ait_hooks.hooks.harvest_session -- SessionEnd synchronous scratch harvester hook.

Intent:
    Purpose: Run ONLY the installed `~/.aitools/bin/ait-harvest.py harvest`
    helper synchronously on `session_end` so session scratch artifacts and
    handoffs are classified, routed, and manifested cleanly, closing issue #196
    (never running `<project>/scripts/ait-harvest.py`), preserving PR #205's
    Grok child `SessionEnd` filter (`event.subagent_context_type`), and skipping
    when `AITOOLS_DEPLOY_IN_PROGRESS` is set.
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

HOOK_ID = "harvest-session"
_DEFAULT_TIMEOUT_SEC = 15.0


def _build_stdin_payload(event: CanonicalEvent) -> str:
    payload: dict[str, Any] = dict(event.raw) if isinstance(event.raw, Mapping) else {}
    if event.session_id and not payload.get("session_id"):
        payload["session_id"] = event.session_id
    if event.cwd and not payload.get("cwd"):
        payload["cwd"] = event.cwd
    if not payload.get("harness"):
        payload["harness"] = event.harness
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False)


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
    """Run installed `~/.aitools/bin/ait-harvest.py harvest` synchronously on SessionEnd."""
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
            log_lines=["harvest-session: ait-harvest.py not found in installed bin_root; scratch not harvested"],
        )

    effective_cwd = event.cwd or (str(ctx.project_root) if ctx.project_root is not None else "")
    cmd: list[str] = [sys.executable, str(helper), "harvest"]
    if event.session_id:
        cmd.extend(["--session", event.session_id])
    if effective_cwd:
        cmd.extend(["--cwd", effective_cwd])

    raw_timeout = config.get("timeout_sec", _DEFAULT_TIMEOUT_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
        else _DEFAULT_TIMEOUT_SEC
    )

    cwd_str: str | None = None
    if effective_cwd and Path(effective_cwd).is_dir():
        cwd_str = effective_cwd
    elif ctx.project_root is not None and ctx.project_root.is_dir():
        cwd_str = str(ctx.project_root)

    try:
        proc = subprocess.run(
            cmd,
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
            log_lines=[f"harvest-session: ait-harvest.py harvest failed: {exc}"],
        )

    log_lines: list[str] = []
    if proc.returncode != 0:
        err_lines = (proc.stderr or proc.stdout).strip().splitlines()
        detail = err_lines[0] if err_lines else f"exit {proc.returncode}"
        log_lines.append(f"harvest-session: ait-harvest.py harvest exited {proc.returncode}: {detail}")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        log_lines=log_lines,
    )


__all__ = ["HOOK_ID", "evaluate"]
