"""ait_hooks.hooks.glossary_skill_guard -- governed vocabulary access reminder.

Intent:
    Purpose: Detect direct reads or searches of the governed glossary registry
    (`registries/glossary.json`, including symlinks resolving to it via
    `ait_hooks.lib.path_walk.resolve_safe_path`) across every supported harness
    (Claude Code Read/Grep, Grok Build read_file/grep, Antigravity read_file,
    Cursor Read) via `CanonicalEvent.file_path`, emit `hook_warn` telemetry
    (`src: "gsg"`), and return an advisory observe context directing the agent
    to the `/glossary` skill without ever blocking tool execution. Never fires
    on mandatory repo rule `.claude/rules/glossary.md`, other `glossary.md`
    files, or non-registry `glossary.json` paths.
    Scope: Symlink-aware path resolution, governed `registries/glossary.json`
    matching, advisory context message, and `hook_warn` telemetry.
    NOT harness wire formatting (`adapters/`) or manifest dispatch (`registry.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.lib.path_walk import resolve_safe_path
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "glossary-skill-guard"

REMINDER_MESSAGE = (
    "You are reading glossary files directly. Use /glossary skill instead — "
    "it provides the governed process for checking definitions, adding terms, "
    "and resolving ambiguities. Reading the file bypasses that process."
)

_GOVERNED_GLOSSARY_REL = "registries/glossary.json"
_GOVERNED_GLOSSARY_SUFFIX = "/registries/glossary.json"


def _is_governed_glossary_path(resolved: Path) -> bool:
    """Return True iff `resolved` targets governed `registries/glossary.json`."""
    posix_lower = resolved.as_posix().lower()
    return posix_lower == _GOVERNED_GLOSSARY_REL or posix_lower.endswith(_GOVERNED_GLOSSARY_SUFFIX)


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Return an observe reminder when `event.file_path` resolves to `registries/glossary.json`."""
    del ctx, config  # Advisory-only guard; never blocks regardless of config mode.

    target = event.file_path
    if not target:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    resolved = resolve_safe_path(target, event.cwd, must_exist=False)
    if resolved is None or not _is_governed_glossary_path(resolved):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    basename = resolved.name or "glossary.json"
    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="observe",
        context=REMINDER_MESSAGE,
        telemetry=[{"type": "hook_warn", "src": "gsg", "d": {"target": basename}}],
    )


__all__ = ["HOOK_ID", "REMINDER_MESSAGE", "evaluate"]
