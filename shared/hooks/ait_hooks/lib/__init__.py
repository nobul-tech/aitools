"""ait_hooks.lib -- shared pure-Python helper libraries for aitools hook evaluators.

Intent:
    Purpose: Host reusable, harness-neutral helper modules shared across hook
    evaluators (such as `delegation_scorer.py` for 8-element delegation-duty
    scoring and future transcript parsers).
    Scope: Package marker only. NOT hook evaluators (`ait_hooks/hooks/`) or
    runtime/adapter layers (`ait_hooks/runtime.py`, `ait_hooks/adapters/`).
    Audience: Hook evaluators under `ait_hooks.hooks` and hook test suites.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

__all__: list[str] = []
