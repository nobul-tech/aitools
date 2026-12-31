"""ait_hooks.adapters.base -- abstract base class and shared ingress helpers for harness adapters.

Intent:
    Purpose: Define the thin ingress/egress/config contract (`HarnessAdapter`)
    that isolates each AI coding harness's native JSON schema, tool naming,
    blocking exit semantics, and hook configuration format from the canonical
    hook engine, together with shared ingress helpers (`extract_tool_response`,
    `extract_read_range`) so all seven harness adapters normalize `tool_response`
    (preserving head + tail up to `TOOL_RESPONSE_MAX_CHARS`) and `read_range`
    without duplicating logic.
    Scope: `HarnessAdapter(ABC)` interface definition and shared ingress
    extraction helpers only. NOT adapter registration (`adapters/__init__.py`)
    or concrete harness implementations.
    Audience: All concrete harness adapters (`claude_code`, `antigravity`,
    `cursor`, Tier-2 adapters), `dispatch.py`, `register-hooks.py`, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
from abc import ABC, abstractmethod
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, Capability, HookVerdict
from ait_hooks.runtime import RuntimeContext

TOOL_RESPONSE_MAX_CHARS = 4096
_HEAD_TAIL_SEP = "\n...\n"
_TOOL_RESPONSE_KEYS: tuple[str, ...] = (
    "tool_response",
    "toolResponse",
    "tool_output",
    "toolOutput",
    "tool_result",
    "toolResult",
    "result",
    "output",
)
_READ_RANGE_KEY_MAP: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("start_line", ("StartLine", "startLine", "start_line")),
    ("end_line", ("EndLine", "endLine", "end_line")),
    ("byte_offset", ("ByteOffset", "byteOffset", "byte_offset")),
    ("offset", ("offset", "Offset")),
    ("limit", ("limit", "Limit")),
)


def _cap_head_tail(text: str, max_chars: int) -> str:
    """Cap `text` to `max_chars` while preserving both leading and trailing sections."""
    if len(text) <= max_chars:
        return text
    if max_chars <= 0:
        return ""
    if max_chars <= len(_HEAD_TAIL_SEP) + 2:
        return text[:max_chars]
    budget = max_chars - len(_HEAD_TAIL_SEP)
    head_len = budget // 2
    tail_len = budget - head_len
    return f"{text[:head_len]}{_HEAD_TAIL_SEP}{text[-tail_len:]}"


def _shrink_json_value(value: Any, str_cap: int, *, depth: int = 0) -> Any:
    """Shrink oversized strings/lists in a JSON structure while preserving metadata keys."""
    if depth >= 6:
        return _cap_head_tail(str(value), str_cap)
    if isinstance(value, str):
        return _cap_head_tail(value, str_cap)
    if isinstance(value, Mapping):
        items = list(value.items())
        if len(items) > 64:
            items = items[:32] + items[-32:]
        return {
            str(k): _shrink_json_value(v, str_cap, depth=depth + 1)
            for k, v in items
        }
    if isinstance(value, list):
        if len(value) > 20:
            head = [_shrink_json_value(v, str_cap, depth=depth + 1) for v in value[:10]]
            tail = [_shrink_json_value(v, str_cap, depth=depth + 1) for v in value[-10:]]
            return [*head, "...", *tail]
        return [_shrink_json_value(v, str_cap, depth=depth + 1) for v in value]
    return value


def extract_tool_response(
    mapping: Mapping[str, Any],
    *,
    max_chars: int = TOOL_RESPONSE_MAX_CHARS,
) -> str:
    """Extract tool response text preserving both head and tail up to `max_chars`.

    For structured dict/list payloads exceeding `max_chars`, shrinks oversized
    nested string values head+tail before capping JSON so trailing metadata
    fields (such as `"note": "Output truncated"` or `"truncated": true`) stay
    intact and valid JSON whenever possible.
    """
    for key in _TOOL_RESPONSE_KEYS:
        val = mapping.get(key)
        if isinstance(val, str):
            if val:
                return _cap_head_tail(val, max_chars)
        elif isinstance(val, (dict, list)) and val:
            try:
                snippet = json.dumps(val, separators=(",", ":"), ensure_ascii=False)
            except (TypeError, ValueError):
                snippet = str(val)
                if snippet:
                    return _cap_head_tail(snippet, max_chars)
                continue
            if len(snippet) <= max_chars:
                return snippet
            candidate = snippet
            for str_cap in (1536, 512, 192, 64):
                shrunk = _shrink_json_value(val, str_cap)
                try:
                    candidate = json.dumps(shrunk, separators=(",", ":"), ensure_ascii=False)
                except (TypeError, ValueError):
                    break
                if len(candidate) <= max_chars:
                    return candidate
            return _cap_head_tail(candidate, max_chars)
    return ""


def extract_read_range(
    primary: Mapping[str, Any],
    fallback: Mapping[str, Any] | None = None,
) -> dict[str, int]:
    """Extract non-bool non-negative integer read-range fields into normalized keys."""
    out: dict[str, int] = {}
    sources = (primary, fallback) if fallback is not None else (primary,)
    for norm_key, aliases in _READ_RANGE_KEY_MAP:
        for src in sources:
            found = False
            for alias in aliases:
                val = src.get(alias)
                if isinstance(val, int) and not isinstance(val, bool) and val >= 0:
                    out[norm_key] = val
                    found = True
                    break
            if found:
                break
    return out


class HarnessAdapter(ABC):
    """Abstract base contract for every harness ingress/egress adapter."""

    harness_id: str = ""
    registration_mode: str = "json-config"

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

    def generate_files(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, str]:
        """Generate relative file paths -> UTF-8 contents for file-based registration modes."""
        del manifest, hooks_root, python_exe, platform
        return {}


__all__ = [
    "HarnessAdapter",
    "TOOL_RESPONSE_MAX_CHARS",
    "extract_read_range",
    "extract_tool_response",
]
