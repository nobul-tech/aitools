"""ait_hooks.hooks.dashboard_serve -- SessionStart dashboard launcher hook.

Intent:
    Purpose: Delegate SessionStart dashboard startup to the installed `aitools`
    CLI (`aitools dashboard --background --project-root <root>`), preserving
    #196 installed-only safety (never executing untrusted
    `<project_root>/scripts/generate-dashboard.py` or repository-local binaries)
    and returning a clean `allow` verdict across macOS, Linux, and Windows.
    Scope: `HOOK_ID`, `evaluate()`, installed `aitools` CLI resolution and
    cross-platform invocation. NOT dashboard server internals (`aitools` CLI).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, find_git_root

HOOK_ID = "dashboard-serve"
_DEFAULT_TIMEOUT_SEC = 10.0


def _resolve_project_root(event: CanonicalEvent, ctx: RuntimeContext) -> Path:
    if ctx.project_root is not None:
        return ctx.project_root
    if event.cwd:
        git_root = find_git_root(event.cwd)
        if git_root is not None:
            return git_root
        return Path(event.cwd)
    return Path.cwd()


def _is_inside_project(candidate: Path, project_root: Path) -> bool:
    """Return True if `candidate` resolves inside `project_root` (#196 safety guard)."""
    try:
        resolved_cand = candidate.resolve()
        resolved_root = project_root.resolve()
    except OSError:
        return True
    return resolved_cand == resolved_root or resolved_cand.is_relative_to(resolved_root)


def _resolve_installed_aitools(
    ctx: RuntimeContext,
    project_root: Path,
    config: Mapping[str, Any],
    env: Mapping[str, str],
) -> Path | None:
    """Locate an installed `aitools` CLI outside `project_root`."""
    explicit = config.get("aitools_bin")
    if isinstance(explicit, (str, Path)) and str(explicit).strip():
        cand = Path(explicit)
        if cand.is_file() and not _is_inside_project(cand, project_root):
            return cand
        return None

    search_path = env.get("PATH")
    if search_path:
        found = shutil.which("aitools", path=search_path)
        if found:
            cand = Path(found)
            if cand.is_file() and not _is_inside_project(cand, project_root):
                return cand

    local_bin = ctx.home / ".local" / "bin"
    candidates = ("aitools.cmd", "aitools.exe", "aitools.ps1", "aitools") if os.name == "nt" else ("aitools",)
    for name in candidates:
        cand = local_bin / name
        if cand.is_file() and not _is_inside_project(cand, project_root):
            return cand

    return None


def _build_dashboard_command(cli_path: Path, project_root: Path) -> list[str]:
    suffix = cli_path.suffix.lower()
    args = ["dashboard", "--background", "--project-root", str(project_root)]
    if suffix == ".py":
        return [sys.executable, str(cli_path), *args]
    if os.name == "nt":
        if suffix == ".ps1":
            pwsh = shutil.which("pwsh") or "pwsh"
            return [pwsh, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(cli_path), *args]
        if suffix in (".cmd", ".bat"):
            return ["cmd", "/c", str(cli_path), *args]
    return [str(cli_path), *args]


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Invoke installed `aitools dashboard --background --project-root <root>`."""
    if event.event != "session_start":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    env: dict[str, str] = dict(os.environ)
    cfg_env = config.get("env")
    if isinstance(cfg_env, Mapping):
        for k, v in cfg_env.items():
            if isinstance(k, str) and isinstance(v, str):
                env[k] = v
    env["HOME"] = str(ctx.home)
    env["USERPROFILE"] = str(ctx.home)

    project_root = _resolve_project_root(event, ctx)
    cli_path = _resolve_installed_aitools(ctx, project_root, config, env)
    if cli_path is None:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    raw_timeout = config.get("timeout_sec", _DEFAULT_TIMEOUT_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
        else _DEFAULT_TIMEOUT_SEC
    )

    cmd = _build_dashboard_command(cli_path, project_root)
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(project_root) if project_root.is_dir() else None,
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
            log_lines=[f"dashboard-serve: invocation failed: {exc}"],
        )

    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip().splitlines()
        summary = detail[0] if detail else f"exit {proc.returncode}"
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="enforce",
            log_lines=[f"dashboard-serve: aitools exited {proc.returncode}: {summary}"],
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context=proc.stdout.strip(),
    )


__all__ = ["HOOK_ID", "evaluate"]
