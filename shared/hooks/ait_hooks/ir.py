"""ait_hooks.ir -- canonical event and verdict intermediate representation.

Intent:
    Purpose: Define the harness-neutral `CanonicalEvent` (11 lifecycle events,
    8 capabilities, multi-file write targets via `file_paths`, PR #205
    compaction/subagent/stop fields, and `tool_response`/`read_range`
    file-read context fields), `HookVerdict`, and deterministic
    `merge_verdicts()` combiner so every hook evaluator can be authored once
    independently of any harness's native wire protocol.
    Scope: Type aliases (`EventType`, `Capability`, `Action`, `Mode`), frozen
    dataclasses (`CanonicalEvent`, `HookVerdict`), and `merge_verdicts()`.
    NOT harness I/O adapters (`adapters/`), runtime I/O (`runtime.py`), or
    filesystem state (`state.py`).
    Audience: All hook evaluators, harness adapters, dispatcher, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Literal, get_args

EventType = Literal[
    "session_start",
    "session_end",
    "subagent_start",
    "pre_compact",
    "post_compact",
    "prompt_submit",
    "pre_model",
    "post_model",
    "pre_tool_use",
    "post_tool_use",
    "stop",
]

Capability = Literal[
    "shell",
    "file_read",
    "file_write",
    "file_search",
    "subagent",
    "workflow",
    "mcp",
    "other",
]

Action = Literal["allow", "deny", "ask", "continue"]
Mode = Literal["enforce", "observe"]

EVENT_TYPES: tuple[str, ...] = get_args(EventType)
CAPABILITIES: tuple[str, ...] = get_args(Capability)
ACTIONS: tuple[str, ...] = get_args(Action)
MODES: tuple[str, ...] = get_args(Mode)

_ACTION_PRECEDENCE: dict[Action, int] = {
    "allow": 0,
    "continue": 1,
    "ask": 2,
    "deny": 3,
}


@dataclass(frozen=True)
class CanonicalEvent:
    """Normalized hook event independent of any native harness wire schema."""

    harness: str
    event: EventType
    session_id: str = ""
    cwd: str = ""
    transcript_path: str = ""
    capability: Capability = "other"
    native_tool: str = ""
    command: str = ""
    file_path: str = ""
    file_paths: tuple[str, ...] = ()
    prompt: str = ""
    subagent_type: str = ""
    workflow_script: str = ""
    workflow_script_path: str = ""
    session_source: str = ""
    invocation_num: int | None = None
    continuation_active: bool = False
    fully_idle: bool = False
    tool_use_id: str = ""
    tool_error: str = ""
    tool_response: str = ""
    read_range: dict[str, int] = field(default_factory=dict)
    last_assistant_message: str = ""
    stop_reason: str = ""
    subagent_context_type: str = ""
    compact_trigger: str = ""
    raw: dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class HookVerdict:
    """Normalized hook evaluation result returned by every hook evaluator."""

    hook_id: str = ""
    action: Action = "allow"
    mode: Mode = "enforce"
    reason: str = ""
    context: str = ""
    updated_input: dict[str, Any] | None = None
    telemetry: list[dict[str, Any]] = field(default_factory=list)
    log_lines: list[str] = field(default_factory=list)
    metadata: dict[str, Any] = field(default_factory=dict)


def _effective_action(verdict: HookVerdict) -> Action:
    """Return effective action after observe-mode downgrade of deny -> allow."""
    if verdict.action == "deny" and verdict.mode == "observe":
        return "allow"
    return verdict.action


def merge_verdicts(verdicts: list[HookVerdict]) -> HookVerdict:
    """Combine multiple hook verdicts deterministically.

    Precedence: deny(enforce) > ask > continue > allow.
    Observe-mode `deny` verdicts downgrade to `allow` while preserving their
    `context`, `telemetry`, and `log_lines`. Non-empty contexts are joined in
    manifest order with "\\n\\n". Winning verdict metadata is preserved without
    allowing lower-precedence or downgraded verdicts to override it.
    """
    if not verdicts:
        return HookVerdict(hook_id="", action="allow", mode="enforce")

    winner = verdicts[0]
    best_action = _effective_action(winner)
    best_rank = _ACTION_PRECEDENCE[best_action]

    contexts: list[str] = []
    telemetry: list[dict[str, Any]] = []
    log_lines: list[str] = []
    updated_input: dict[str, Any] | None = None

    for verdict in verdicts:
        eff_action = _effective_action(verdict)
        eff_rank = _ACTION_PRECEDENCE[eff_action]
        if eff_rank > best_rank:
            winner = verdict
            best_action = eff_action
            best_rank = eff_rank

        if verdict.context:
            contexts.append(verdict.context)
        if verdict.telemetry:
            telemetry.extend(verdict.telemetry)
        if verdict.log_lines:
            log_lines.extend(verdict.log_lines)
        if verdict.updated_input is not None:
            updated_input = dict(verdict.updated_input)

    if winner.updated_input is not None:
        updated_input = dict(winner.updated_input)

    if best_action != "allow":
        merged_metadata = dict(winner.metadata)
        merged_reason = winner.reason
    else:
        merged_metadata = {}
        for verdict in verdicts:
            if verdict.action == "allow" and verdict.metadata:
                merged_metadata.update(verdict.metadata)
        if not merged_metadata and winner.metadata:
            merged_metadata = dict(winner.metadata)
        merged_reason = winner.reason if winner.action == "allow" else ""

    return HookVerdict(
        hook_id=winner.hook_id,
        action=best_action,
        mode=winner.mode,
        reason=merged_reason,
        context="\n\n".join(contexts),
        updated_input=updated_input,
        telemetry=telemetry,
        log_lines=log_lines,
        metadata=merged_metadata,
    )
