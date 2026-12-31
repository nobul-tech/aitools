"""ait_hooks.hooks.sh_file_fixup -- universal PostToolUse .sh auto-fixup hook.

Intent:
    Purpose: Automatically repair all `.sh` scripts touched by any harness
    write, edit, or multi-file patch (`event.file_paths`, `event.file_path`,
    or raw `tool_input`): strip CRLF bytes to LF in pure Python, set the POSIX
    executable bit (`os.chmod` when `os.name != "nt"`), and promote tracked git
    index entries from `100644` to `100755` via `git update-index --chmod=+x`
    without relying on Perl or `cygpath`, handling Windows backslash paths,
    spaces, symlinks, and relative paths cleanly across macOS, Linux, and
    Windows.
    Scope: Multi-file target collection and resolved-target deduplication,
    component-wise symlink-aware target path resolution anchored to `event.cwd`
    via `ait_hooks.lib.path_walk.resolve_safe_path`, pure-Python CRLF strip,
    POSIX chmod, git index check/update with shell-quoted remediation on
    failure, and `hook_fire` telemetry (`src: "fixup"`). NOT harness wire
    formatting (`adapters/`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import shlex
import stat
import subprocess
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.lib.path_walk import resolve_safe_path
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "sh-file-fixup"

_GIT_SUBPROCESS_TIMEOUT_SEC = 10.0
_GIT_MODE_RE = re.compile(r"^([0-7]{6}) ")


def _first_line(text: str) -> str:
    """Return the first non-empty line of command output (or stripped first line)."""
    if not text:
        return ""
    lines = text.splitlines()
    for line in lines:
        stripped = line.strip()
        if stripped:
            return stripped
    return lines[0].strip() if lines else ""


def _extract_raw_path(event: CanonicalEvent) -> str:
    """Extract target file path from `event.file_path` or PR #205 `tool_input` fallback."""
    if event.file_path:
        return event.file_path
    if isinstance(event.raw, Mapping):
        tool_input = event.raw.get("tool_input")
        if not isinstance(tool_input, Mapping):
            tool_input = event.raw.get("toolInput")
        if isinstance(tool_input, Mapping):
            for key in ("file_path", "path"):
                val = tool_input.get(key)
                if isinstance(val, str) and val:
                    return val
    return ""


def _extract_raw_paths(event: CanonicalEvent) -> list[str]:
    """Collect unique raw target paths from `event.file_paths`, `event.file_path`, or raw fallback."""
    candidates: list[str] = []
    seen: set[str] = set()

    for raw in event.file_paths:
        if isinstance(raw, str) and raw and raw not in seen:
            seen.add(raw)
            candidates.append(raw)

    if event.file_path and event.file_path not in seen:
        seen.add(event.file_path)
        candidates.append(event.file_path)

    if not candidates:
        fallback = _extract_raw_path(event)
        if fallback:
            candidates.append(fallback)

    return candidates


def _resolve_target_path(raw_path: str, raw_cwd: str) -> Path | None:
    """Resolve `raw_path` via component-wise symlink-aware walker anchored to `raw_cwd`."""
    resolved = resolve_safe_path(raw_path, raw_cwd, must_exist=True)
    if resolved is None:
        return None
    try:
        if not resolved.is_file():
            return None
    except OSError:
        return None
    return resolved


def _run_git(args: list[str], cwd: Path) -> subprocess.CompletedProcess[str] | None:
    """Run a git subcommand in `cwd` without a shell; return None if git is unavailable."""
    try:
        return subprocess.run(
            ["git", *args],
            cwd=str(cwd),
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=_GIT_SUBPROCESS_TIMEOUT_SEC,
            check=False,
        )
    except (FileNotFoundError, OSError, subprocess.TimeoutExpired):
        return None


def _fixup_single_target(target: Path) -> tuple[str, dict[str, Any]] | None:
    """Repair CRLF, POSIX +x, and git index mode for one resolved `.sh` file."""
    fixed: list[str] = []
    failed: list[str] = []
    fail_details: list[str] = []

    # 1. Pure-Python CRLF -> LF strip (binary mode preserves LF on Windows too)
    try:
        raw_bytes = target.read_bytes()
        if b"\r" in raw_bytes:
            fixed_bytes = raw_bytes.replace(b"\r\n", b"\n")
            if fixed_bytes.endswith(b"\r"):
                fixed_bytes = fixed_bytes[:-1]
            if fixed_bytes != raw_bytes:
                target.write_bytes(fixed_bytes)
                fixed.append("CRLF->LF")
    except OSError as exc:
        failed.append("CRLF->LF")
        fail_details.append(f"CRLF->LF: {exc}")

    # 2. POSIX executable bit on disk (skipped on Windows where POSIX mode bits do not apply)
    if os.name != "nt":
        try:
            st_mode = target.stat().st_mode
            if not (st_mode & stat.S_IXUSR):
                new_mode = st_mode | stat.S_IXUSR
                if st_mode & stat.S_IRGRP:
                    new_mode |= stat.S_IXGRP
                if st_mode & stat.S_IROTH:
                    new_mode |= stat.S_IXOTH
                os.chmod(target, stat.S_IMODE(new_mode))
                fixed.append("+x")
        except OSError as exc:
            failed.append("+x")
            fail_details.append(f"+x: {exc}")

    # 3. Git index executable bit (all OSes — runs with cwd=target.parent)
    target_dir = target.parent
    base = target.name
    inside = _run_git(["rev-parse", "--is-inside-work-tree"], target_dir)
    if inside is not None and inside.returncode == 0 and inside.stdout.strip() == "true":
        ls_proc = _run_git(["ls-files", "-s", "--", base], target_dir)
        index_mode = ""
        if ls_proc is None:
            failed.append("git-mode-check")
            quoted_dir = shlex.quote(str(target_dir))
            fail_details.append(
                f"git-mode-check: git ls-files timed out or failed in {quoted_dir}, "
                f"so the index mode is unknown; check the repo with: git -C {quoted_dir} status"
            )
        elif ls_proc.returncode == 0:
            match = _GIT_MODE_RE.match(ls_proc.stdout)
            if match:
                index_mode = match.group(1)
        else:
            err_line = _first_line(ls_proc.stderr or ls_proc.stdout)
            failed.append("git-mode-check")
            quoted_dir = shlex.quote(str(target_dir))
            fail_details.append(
                f"git-mode-check: git ls-files failed in {quoted_dir} ({err_line}), "
                f"so the index mode is unknown; check the repo with: git -C {quoted_dir} status"
            )

        if index_mode == "100644":
            ui_proc = _run_git(["update-index", "--chmod=+x", "--", base], target_dir)
            if ui_proc is not None and ui_proc.returncode == 0:
                fixed.append("git+x")
            else:
                err_line = (
                    _first_line(ui_proc.stderr or ui_proc.stdout)
                    if ui_proc is not None
                    else "git update-index timed out or could not execute"
                )
                failed.append("git+x")
                quoted_dir = shlex.quote(str(target_dir))
                quoted_base = shlex.quote(base)
                fail_details.append(
                    f"git+x: {err_line}; run: git -C {quoted_dir} update-index --chmod=+x -- {quoted_base}"
                )

    if not fixed and not failed:
        return None

    fixed_str = " ".join(fixed)
    failed_str = " ".join(failed)
    msg = f"sh-file-fixup: {base}"
    if fixed_str:
        msg += f" \u2014 fixed: {fixed_str} (applied after the tool ran)"
    if failed_str:
        detail_suffix = "".join(f"; {item}" for item in fail_details)
        msg += f" \u2014 fix failed: {failed_str}{detail_suffix}"

    telemetry_item: dict[str, Any] = {
        "type": "hook_fire",
        "src": "fixup",
        "d": {"file": base, "action": fixed_str, "failed": failed_str},
    }
    return msg, telemetry_item


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Fix CRLF line endings, POSIX +x mode, and git index mode for all patched `.sh` files."""
    del ctx, config  # PostToolUse auto-fixup never blocks; telemetry emitted by registry.py.

    raw_paths = _extract_raw_paths(event)
    if not raw_paths:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    messages: list[str] = []
    telemetry_items: list[dict[str, Any]] = []
    seen_targets: set[str] = set()

    for raw_path in raw_paths:
        target = _resolve_target_path(raw_path, event.cwd)
        if target is None or not target.name.endswith(".sh"):
            continue
        target_key = os.path.normcase(str(target))
        if target_key in seen_targets:
            continue
        seen_targets.add(target_key)

        result = _fixup_single_target(target)
        if result is not None:
            msg, tel = result
            messages.append(msg)
            telemetry_items.append(tel)

    if not messages:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        context="\n".join(messages),
        telemetry=telemetry_items,
    )


__all__ = ["HOOK_ID", "evaluate"]
