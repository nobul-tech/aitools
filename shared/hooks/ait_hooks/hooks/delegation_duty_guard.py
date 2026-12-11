"""ait_hooks.hooks.delegation_duty_guard -- universal subagent delegation-duty guard.

Intent:
    Purpose: Remind the delegating agent to load `/delegate` on every subagent
    launch (`capability == "subagent"` across Claude Code `Agent|Task`, Grok
    Build `spawn_subagent`, Antigravity `invoke_subagent`, Cursor
    `Task`/`subagentStart`, and Codex `spawn_agent`), score `event.prompt`
    against the eight `/delegate` v2.0 duty elements via
    `ait_hooks.lib.delegation_scorer`, and emit `delegation` telemetry
    (`src: "ddg"`), respecting observe (default) vs. enforce mode.
    Scope: Event filtering, prompt presence detection, delegation scoring,
    message formatting, and telemetry record construction. NOT workflow script
    AST/lexer checking (`workflow-delegation-guard.sh`), or harness wire
    formatting (`adapters/`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict, Mode
from ait_hooks.lib.delegation_scorer import (
    DEFAULT_MAX_CHARS,
    DUTY_TOTAL,
    score_delegation_prompt,
)
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "delegation-duty-guard"

REMINDER = (
    "[delegation-guard] Load /delegate before every Agent and Workflow call; "
    "the prompt must tell the delegate to read every user- and project-scope "
    "rule and CLAUDE.md, load /delegate, and pass both on."
)

_PROMPT_KEYS: tuple[str, ...] = ("prompt", "Prompt", "task")


def _mapping_has_prompt_key(mapping: Mapping[str, Any]) -> bool:
    for key in _PROMPT_KEYS:
        if key in mapping and isinstance(mapping.get(key), str):
            return True
    return False


def _has_explicit_empty_prompt(raw: Mapping[str, Any]) -> bool:
    """Return True if raw payload explicitly supplies a string prompt/task key."""
    if not isinstance(raw, Mapping) or not raw:
        return False

    for container_key in ("tool_input", "toolInput"):
        container = raw.get(container_key)
        if isinstance(container, Mapping) and _mapping_has_prompt_key(container):
            return True

    tool_call = raw.get("toolCall")
    if isinstance(tool_call, Mapping):
        args = tool_call.get("args")
        if isinstance(args, Mapping):
            if _mapping_has_prompt_key(args):
                return True
            subagents = args.get("Subagents") or args.get("subagents")
            if isinstance(subagents, list):
                for item in subagents:
                    if isinstance(item, Mapping) and _mapping_has_prompt_key(item):
                        return True

    return _mapping_has_prompt_key(raw)


def _max_chars_from_config(config: Mapping[str, Any]) -> int:
    raw = config.get("max_chars")
    if isinstance(raw, int) and not isinstance(raw, bool) and raw > 0:
        return raw
    return DEFAULT_MAX_CHARS


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Evaluate a subagent launch event against the eight delegation-duty elements."""
    del ctx  # Telemetry emission is handled centrally by registry.py.
    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}
    mode: Mode = "enforce" if cfg.get("mode") == "enforce" else "observe"

    if event.capability != "subagent":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=mode)

    tool = event.native_tool or "subagent"

    if not event.prompt and not _has_explicit_empty_prompt(event.raw):
        msg = f"{REMINDER}\n[delegation-guard] {tool}: no prompt in the input; duty elements not checked."
        telemetry = [
            {
                "type": "delegation",
                "src": "ddg",
                "d": {
                    "score": 0,
                    "total": DUTY_TOTAL,
                    "missing": "",
                    "mode": mode,
                    "tool": tool,
                    "checked": 0,
                },
            }
        ]
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode=mode,
            context=msg,
            telemetry=telemetry,
            metadata={"score": 0, "total": DUTY_TOTAL, "missing": [], "checked": 0},
        )

    res = score_delegation_prompt(event.prompt, max_chars=_max_chars_from_config(cfg))
    missing_csv = ",".join(res.missing)
    telemetry = [
        {
            "type": "delegation",
            "src": "ddg",
            "d": {
                "score": res.score,
                "total": res.total,
                "missing": missing_csv,
                "mode": mode,
                "tool": tool,
                "checked": 1,
            },
        }
    ]
    meta = {
        "score": res.score,
        "total": res.total,
        "missing": list(res.missing),
        "checked": 1,
    }

    if res.score >= res.total or not res.missing:
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode=mode,
            context=REMINDER,
            telemetry=telemetry,
            metadata=meta,
        )

    reminder_line = (
        f"[delegation-guard] {tool}: {res.score}/{res.total} duty elements. "
        f"Missing: {missing_csv}."
    )
    msg = f"{REMINDER}\n{reminder_line} {res.guidance} See the /delegate skill."

    if mode == "enforce":
        return HookVerdict(
            hook_id=HOOK_ID,
            action="deny",
            mode="enforce",
            reason=msg,
            context="",
            telemetry=telemetry,
            metadata=meta,
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="observe",
        context=msg,
        telemetry=telemetry,
        metadata=meta,
    )


__all__ = ["HOOK_ID", "REMINDER", "evaluate"]
