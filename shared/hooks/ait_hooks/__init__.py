"""ait_hooks -- canonical harness-agnostic hook engine for aitools.

Intent:
    Purpose: Package marker and schema version export for the canonical Python
    3.10+ stdlib hook runtime (`shared/hooks/ait_hooks/`).
    Scope: Package metadata (`SCHEMA_VERSION`) only. NOT IR definitions (`ir.py`),
    runtime helpers (`runtime.py`), or temp state helpers (`state.py`).
    Audience: `shared/hooks/dispatch.py`, hook evaluators, adapters, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

SCHEMA_VERSION = "2.0"

__all__ = ["SCHEMA_VERSION"]
