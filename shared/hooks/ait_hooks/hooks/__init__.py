"""ait_hooks.hooks -- canonical harness-agnostic hook evaluators.

Intent:
    Purpose: Package marker for pure-Python hook evaluator modules loaded by
    `ait_hooks.registry` via `importlib.import_module("ait_hooks.hooks.<name>")`.
    Scope: Package marker only; modules are imported lazily by `registry.py` so
    dispatch cold-start only loads evaluators selected for the active event.
    NOT dispatch orchestration (`dispatch.py`) or harness adapters (`adapters/`).
    Audience: `ait_hooks.registry`, hook evaluators, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

__all__: list[str] = []
