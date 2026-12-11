"""ait_hooks.dedup -- cross-harness Cursor/Grok/Claude double-execution guard.

Intent:
    Purpose: Prevent duplicate hook execution when Cursor Agents Window or Grok
    TUI loads `~/.claude/settings.json` via third-party compatibility alongside
    native `~/.cursor/hooks.json` or `~/.grok/hooks/*.json` registrations
    (HAK-5 / Review Focus #2).
    Scope: `should_skip_compat_duplicate()` and fail-safe `.deployed-harnesses.json`
    reading. NOT hook registration or adapter selection.
    Audience: `shared/hooks/dispatch.py` and unit tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
from collections.abc import Mapping
from pathlib import Path

_CURSOR_ENV_VARS: tuple[str, ...] = (
    "CURSOR_PLUGIN_ROOT",
    "CURSOR_VERSION",
    "CURSOR_PROJECT_DIR",
)
_GROK_ENV_VARS: tuple[str, ...] = ("GROK_HOOK_EVENT",)
_DEPLOYED_FILENAME = ".deployed-harnesses.json"


def _has_nonempty_env(env: Mapping[str, str], keys: tuple[str, ...]) -> bool:
    for key in keys:
        val = env.get(key)
        if isinstance(val, str) and val.strip():
            return True
    return False


def _load_deployed_harnesses(hooks_root: Path) -> frozenset[str]:
    """Read deployed harness IDs from `<hooks_root>/.deployed-harnesses.json`.

    Supports both list form (`["claude-code", "cursor"]`) and object form
    (`{"harnesses": ["claude-code", "cursor"]}`). Fail-safe: returns empty set
    on missing, unreadable, or corrupt files without raising.
    """
    deployed_path = hooks_root / _DEPLOYED_FILENAME
    try:
        raw_text = deployed_path.read_text(encoding="utf-8", errors="replace")
        parsed = json.loads(raw_text)
    except (OSError, json.JSONDecodeError, ValueError):
        return frozenset()

    items: object
    if isinstance(parsed, list):
        items = parsed
    elif isinstance(parsed, dict):
        items = parsed.get("harnesses")
    else:
        return frozenset()

    if isinstance(items, list):
        return frozenset(item.strip() for item in items if isinstance(item, str) and item.strip())
    return frozenset()


def should_skip_compat_duplicate(
    harness_id: str,
    env: Mapping[str, str],
    hooks_root: Path,
) -> bool:
    """Return True only when a Claude Code compat invocation should no-op.

    Cursor signals (`CURSOR_PLUGIN_ROOT`, `CURSOR_VERSION`, `CURSOR_PROJECT_DIR`)
    are checked before Claude or Grok signals (Superpowers hardening / HAK-1).
    Native harness invocations (`harness_id != "claude-code"`) always return False.
    """
    if harness_id != "claude-code":
        return False

    has_cursor = _has_nonempty_env(env, _CURSOR_ENV_VARS)
    has_grok = _has_nonempty_env(env, _GROK_ENV_VARS)
    if not has_cursor and not has_grok:
        return False

    deployed = _load_deployed_harnesses(hooks_root)
    if not deployed:
        return False

    if has_cursor and "cursor" in deployed:
        return True
    if has_grok and "grok-tui" in deployed:
        return True
    return False


__all__ = ["should_skip_compat_duplicate"]
