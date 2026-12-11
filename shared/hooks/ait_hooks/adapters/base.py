"""ait_hooks.adapters.base -- abstract base class for harness I/O adapters.

Intent:
    Purpose: Define the thin ingress/egress/config contract (`HarnessAdapter`)
    that isolates each AI coding harness's native JSON schema, tool naming,
    blocking exit semantics, and hook configuration format from the canonical
    hook engine.
    Scope: `HarnessAdapter(ABC)` interface definition only. NOT adapter
    registration (`adapters/__init__.py`) or concrete harness implementations.
    Audience: All concrete harness adapters (`claude_code`, `antigravity`,
    `cursor`, Tier-2 adapters), `dispatch.py`, `register-hooks.py`, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from abc import ABC, abstractmethod
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, Capability, HookVerdict
from ait_hooks.runtime import RuntimeContext


class HarnessAdapter(ABC):
    """Abstract base contract for every harness ingress/egress adapter."""

    harness_id: str = ""

    @abstractmethod
    def parse_input(
        self,
        raw: dict[str, Any],
        native_event: str,
        env: Mapping[str, str],
    ) -> CanonicalEvent:
        """Convert a native harness payload and environment into a CanonicalEvent."""

    @abstractmethod
    def format_output(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        """Translate a merged HookVerdict into `(exit_code, stdout, stderr)`."""

    @abstractmethod
    def tool_display_name(self, capability: Capability) -> str:
        """Return the harness-native tool display name for an abstract capability."""

    @abstractmethod
    def generate_config(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, Any]:
        """Generate the native hook registration payload for this harness."""


__all__ = ["HarnessAdapter"]
