"""ait_hooks.hooks.blocked_subagent_guard -- declarative blocked subagent type guard.

Intent:
    Purpose: Replace `block-claude-code-guide.sh` and `block-explore-agent.sh`
    with one declarative, harness-agnostic PreToolUse subagent guard driven by
    `config["blocked_types"]` (with byte-equivalent built-in defaults for
    `claude-code-guide` [src: `bccg`] and `Explore` [src: `bea`]), emitting
    `action="deny"`, `metadata={"claude_style": "permission_decision"}`, and
    `hook_block` telemetry so Claude Code receives `exit 0` +
    `hookSpecificOutput.permissionDecision == "deny"` while Antigravity and
    Cursor receive their native deny responses.
    Scope: Subagent type matching, built-in default blocklist, declarative
    `config["blocked_types"]` lookup, and `hook_block` telemetry. NOT adapter
    wire formatting (`adapters/`) or manifest dispatch (`registry.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict, Mode
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "blocked-subagent-guard"

CLAUDE_CODE_GUIDE_REASON = (
    "claude-code-guide subagent is DENIED. It is a Haiku-based built-in that "
    "returns inaccurate schema information — it caused a production incident "
    "where all hooks were disabled (issue #34730). DO NOT retry this call.\n\n"
    "For Claude Code documentation (hooks, settings, permissions, subagents, "
    "MCP), use the chrome-devtools skill to navigate to the .md pages at "
    "code.claude.com/docs/en/*.md and read the rendered content. Key pages:\n"
    "  - Hooks: code.claude.com/docs/en/hooks.md\n"
    "  - Permissions: code.claude.com/docs/en/permissions.md\n"
    "  - Sub-agents: code.claude.com/docs/en/sub-agents.md\n"
    "  - Settings: code.claude.com/docs/en/settings.md\n"
    "  - MCP: code.claude.com/docs/en/mcp.md\n\n"
    "Quick reference — hook type schemas:\n"
    '  type: "command" requires: command (string, shell command to execute)\n'
    '  type: "prompt"  requires: prompt (string, static LLM prompt text)\n'
    '  type: "http"    requires: url (string, endpoint URL)\n'
    '  type: "agent"   requires: prompt (string, task for subagent)\n\n'
    "Never mix these — a command-type hook with a prompt field or a "
    "prompt-type hook with a command field will break settings.json "
    "validation and disable ALL hooks."
)

EXPLORE_REASON = (
    "The 'Explore' subagent is DISABLED in this harness by operator policy. "
    "Use subagent_type 'general-purpose' instead for read-only research, "
    "search, and multi-file exploration. DO NOT retry this call with 'Explore'."
)

DEFAULT_BLOCKED_TYPES: dict[str, dict[str, str]] = {
    "claude-code-guide": {
        "reason": CLAUDE_CODE_GUIDE_REASON,
        "src": "bccg",
        "claude_style": "permission_decision",
    },
    "Explore": {
        "reason": EXPLORE_REASON,
        "src": "bea",
        "claude_style": "permission_decision",
    },
}


def _resolve_block_entry(
    subagent_type: str,
    config: Mapping[str, Any],
) -> tuple[str, str, str] | None:
    """Return `(reason, src, claude_style)` if `subagent_type` is blocked, else None."""
    raw_map = config.get("blocked_types")
    blocked_map: Mapping[str, Any] = (
        raw_map if isinstance(raw_map, Mapping) else DEFAULT_BLOCKED_TYPES
    )
    if subagent_type not in blocked_map:
        return None

    spec = blocked_map[subagent_type]
    default_reason = (
        f"The '{subagent_type}' subagent is DISABLED in this harness by operator "
        f"policy. DO NOT retry this call with '{subagent_type}'."
    )
    if isinstance(spec, str):
        return (spec or default_reason), "bsg", "permission_decision"
    if isinstance(spec, Mapping):
        reason = spec.get("reason")
        src = spec.get("src")
        claude_style = spec.get("claude_style")
        return (
            reason if isinstance(reason, str) and reason else default_reason,
            src if isinstance(src, str) and src else "bsg",
            claude_style if isinstance(claude_style, str) and claude_style else "permission_decision",
        )
    return default_reason, "bsg", "permission_decision"


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Block configured subagent types with corrective context and telemetry."""
    del ctx  # Telemetry emission is handled centrally by registry.py.
    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}
    mode: Mode = "observe" if cfg.get("mode") == "observe" else "enforce"

    if event.capability != "subagent" or not event.subagent_type:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=mode)

    matched = _resolve_block_entry(event.subagent_type, cfg)
    if matched is None:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=mode)

    reason, src, claude_style = matched
    if mode == "observe":
        return HookVerdict(
            hook_id=HOOK_ID,
            action="deny",
            mode="observe",
            reason=reason,
            context=reason,
            telemetry=[
                {
                    "type": "hook_warn",
                    "src": src,
                    "d": {"blocked": event.subagent_type, "mode": "observe"},
                }
            ],
            log_lines=[f"[WOULD-BLOCK] subagent_type={event.subagent_type}"],
            metadata={"claude_style": claude_style, "blocked": event.subagent_type},
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="deny",
        mode="enforce",
        reason=reason,
        context="",
        telemetry=[{"type": "hook_block", "src": src, "d": {"blocked": event.subagent_type}}],
        metadata={"claude_style": claude_style, "blocked": event.subagent_type},
    )


__all__ = [
    "CLAUDE_CODE_GUIDE_REASON",
    "DEFAULT_BLOCKED_TYPES",
    "EXPLORE_REASON",
    "HOOK_ID",
    "evaluate",
]
