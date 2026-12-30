"""ait_hooks.adapters -- harness adapter registry.

Intent:
    Purpose: Provide the central adapter lookup and registration table used by
    `dispatch.py` and `register-hooks.py` to resolve a `HarnessAdapter` by
    `harness_id`.
    Scope: `HarnessAdapter` re-export and `register_adapter`,
    `unregister_adapter`, `get_adapter`, `list_adapters`. NOT concrete harness
    adapter implementations (registered here as they are added).
    Audience: `shared/hooks/dispatch.py`, `scripts/register-hooks.py`, concrete
    adapters, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from ait_hooks.adapters.base import HarnessAdapter

_ADAPTERS: dict[str, HarnessAdapter] = {}


def register_adapter(adapter: HarnessAdapter) -> None:
    """Register a concrete `HarnessAdapter` under its `harness_id`."""
    if not isinstance(adapter, HarnessAdapter):
        raise TypeError(f"Expected HarnessAdapter, got {type(adapter).__name__}")
    harness_id = getattr(adapter, "harness_id", "")
    if not isinstance(harness_id, str) or not harness_id.strip():
        raise ValueError("HarnessAdapter.harness_id must be a non-empty string")
    _ADAPTERS[harness_id] = adapter


def unregister_adapter(harness_id: str) -> None:
    """Remove an adapter from the registry if present (no-op if absent)."""
    _ADAPTERS.pop(harness_id, None)


def get_adapter(harness_id: str) -> HarnessAdapter:
    """Return the registered `HarnessAdapter` for `harness_id` or raise KeyError."""
    if harness_id not in _ADAPTERS:
        raise KeyError(harness_id)
    return _ADAPTERS[harness_id]


def list_adapters() -> list[str]:
    """Return sorted registered adapter harness IDs."""
    return sorted(_ADAPTERS.keys())


from ait_hooks.adapters.antigravity import AntigravityAdapter
from ait_hooks.adapters.claude_code import ClaudeCodeAdapter
from ait_hooks.adapters.codex import CodexAdapter
from ait_hooks.adapters.cursor import CursorAdapter
from ait_hooks.adapters.gemini_cli import GeminiCliAdapter
from ait_hooks.adapters.grok_tui import GrokTuiAdapter
from ait_hooks.adapters.opencode import OpenCodeAdapter

register_adapter(AntigravityAdapter())
register_adapter(ClaudeCodeAdapter())
register_adapter(CodexAdapter())
register_adapter(CursorAdapter())
register_adapter(GeminiCliAdapter())
register_adapter(GrokTuiAdapter())
register_adapter(OpenCodeAdapter())

__all__ = [
    "AntigravityAdapter",
    "ClaudeCodeAdapter",
    "CodexAdapter",
    "CursorAdapter",
    "GeminiCliAdapter",
    "GrokTuiAdapter",
    "HarnessAdapter",
    "OpenCodeAdapter",
    "get_adapter",
    "list_adapters",
    "register_adapter",
    "unregister_adapter",
]
