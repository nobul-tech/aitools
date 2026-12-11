"""ait_hooks.hooks.glossary_skill_guard -- governed vocabulary access reminder.

Intent:
    Purpose: Detect direct reads or searches of glossary files (`*glossary.json`
    or `*glossary.md`) across every supported harness (Claude Code Read/Grep,
    Grok Build read_file/grep, Antigravity read_file, Cursor Read) via
    `CanonicalEvent.file_path`, emit `hook_warn` telemetry (`src: "gsg"`), and
    return an advisory observe context directing the agent to the `/glossary`
    skill without ever blocking tool execution.
    Scope: Path matching, advisory context message, and `hook_warn` telemetry.
    NOT harness wire formatting (`adapters/`) or manifest dispatch (`registry.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from pathlib import PurePosixPath
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "glossary-skill-guard"

REMINDER_MESSAGE = (
    "You are reading glossary files directly. Use /glossary skill instead — "
    "it provides the governed process for checking definitions, adding terms, "
    "and resolving ambiguities. Reading the file bypasses that process."
)

_GLOSSARY_SUFFIXES: tuple[str, ...] = ("glossary.json", "glossary.md")


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Return an observe reminder when `event.file_path` targets a glossary file."""
    del ctx, config  # Advisory-only guard; never blocks regardless of config mode.

    target = event.file_path
    if not target:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    normalized = target.replace("\\", "/")
    if not normalized.lower().endswith(_GLOSSARY_SUFFIXES):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    basename = PurePosixPath(normalized).name or normalized
    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="observe",
        context=REMINDER_MESSAGE,
        telemetry=[{"type": "hook_warn", "src": "gsg", "d": {"target": basename}}],
    )


__all__ = ["HOOK_ID", "REMINDER_MESSAGE", "evaluate"]
