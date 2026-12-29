"""ait_hooks.adapters.cursor -- Cursor Agents Window ingress/egress/config adapter.

Intent:
    Purpose: Translate Cursor Agents Window & Cloud hook payloads into
    `CanonicalEvent`, format merged `HookVerdict` values into Cursor's strict
    snake_case JSON wire contract (valid JSON on every permission hook with zero
    foreign harness keys, queueing `preToolUse` observe context for single-drain
    `postToolUse` delivery), supply native tool display names, and generate
    `~/.cursor/hooks.json` (`version: 1`, flat handler arrays).
    Scope: `CursorAdapter` implementation only. NOT adapter registry wiring
    (`adapters/__init__.py`) or other harnesses.
    Audience: `shared/hooks/dispatch.py`, `scripts/register-hooks.py`, and
    adapter tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.adapters.base import HarnessAdapter
from ait_hooks.ir import CanonicalEvent, Capability, EventType, HookVerdict
from ait_hooks.runtime import RuntimeContext, drain_pending_context, enqueue_pending_context

DEFAULT_TIMEOUT_SEC = 30

_NATIVE_TO_CANONICAL_EVENT: dict[str, EventType] = {
    "sessionStart": "session_start",
    "sessionEnd": "session_end",
    "subagentStart": "subagent_start",
    "beforeSubmitPrompt": "prompt_submit",
    "preToolUse": "pre_tool_use",
    "beforeShellExecution": "pre_tool_use",
    "beforeReadFile": "pre_tool_use",
    "beforeMCPExecution": "pre_tool_use",
    "postToolUse": "post_tool_use",
    "postToolUseFailure": "post_tool_use",
    "afterFileEdit": "post_tool_use",
    "stop": "stop",
    # Canonical pass-through names
    "session_start": "session_start",
    "session_end": "session_end",
    "subagent_start": "subagent_start",
    "prompt_submit": "prompt_submit",
    "pre_tool_use": "pre_tool_use",
    "post_tool_use": "post_tool_use",
    "stop": "stop",
}

_CANONICAL_TO_NATIVE_EVENT: dict[str, str] = {
    "session_start": "sessionStart",
    "session_end": "sessionEnd",
    "subagent_start": "subagentStart",
    "prompt_submit": "beforeSubmitPrompt",
    "pre_tool_use": "preToolUse",
    "post_tool_use": "postToolUse",
    "stop": "stop",
}

_TOOL_EVENTS: frozenset[str] = frozenset({"preToolUse", "postToolUse"})

_TOOL_DISPLAY_NAMES: dict[Capability, str] = {
    "shell": "Shell",
    "file_read": "Read",
    "file_write": "Write",
    "file_search": "Grep",
    "subagent": "Task",
    "workflow": "Workflow",
    "mcp": "MCP",
    "other": "Tool",
}

_DEFAULT_CAPABILITY_MATCHERS: dict[str, str] = {
    "shell": "Shell",
    "file_read": "Read",
    "file_write": "Write",
    "file_search": "Grep",
    "subagent": "Task",
    "workflow": "",
    "mcp": "MCP:.*",
}

_SHELL_TOOLS: frozenset[str] = frozenset({"Shell", "Bash"})
_FILE_READ_TOOLS: frozenset[str] = frozenset({"Read"})
_FILE_WRITE_TOOLS: frozenset[str] = frozenset({"Write", "Edit", "StrReplace"})
_FILE_SEARCH_TOOLS: frozenset[str] = frozenset({"Grep", "Glob"})
_SUBAGENT_TOOLS: frozenset[str] = frozenset({"Task"})

_TOOL_RESPONSE_MAX_CHARS = 4096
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


def _extract_tool_response(mapping: Mapping[str, Any]) -> str:
    """Extract tool response text (string or compact JSON snippet, capped at 4,096 chars)."""
    for key in _TOOL_RESPONSE_KEYS:
        val = mapping.get(key)
        if isinstance(val, str):
            if val:
                return val[:_TOOL_RESPONSE_MAX_CHARS]
        elif isinstance(val, (dict, list)) and val:
            try:
                snippet = json.dumps(val, separators=(",", ":"), ensure_ascii=False)
            except (TypeError, ValueError):
                snippet = str(val)
            if snippet:
                return snippet[:_TOOL_RESPONSE_MAX_CHARS]
    return ""


def _extract_read_range(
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


def _first_non_empty_str(mapping: Mapping[str, Any], *keys: str) -> str:
    """Return the first non-empty string value among `keys`, else `""`."""
    for key in keys:
        val = mapping.get(key)
        if isinstance(val, str) and val:
            return val
    return ""


def _first_list_str(value: Any) -> str:
    if isinstance(value, (list, tuple)):
        for item in value:
            if isinstance(item, str) and item:
                return item
    return ""


def _extract_subagent_context_type(raw: Mapping[str, Any]) -> str:
    for key in ("subagent_type", "subagentType"):
        val = raw.get(key)
        if isinstance(val, str) and val.strip():
            return val
    return ""


def _json_line(payload: dict[str, Any]) -> str:
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False) + "\n"


def _normalize_posix_path(path_or_str: str | Path) -> str:
    return str(path_or_str).replace("\\", "/")


def _merge_matcher_tokens(patterns: list[str]) -> str:
    seen: set[str] = set()
    merged: list[str] = []
    for pattern in patterns:
        for part in pattern.split("|"):
            tok = part.strip()
            if tok and tok not in seen:
                seen.add(tok)
                merged.append(tok)
    return "|".join(merged)


def _matches_harness(entry: Mapping[str, Any], harness_id: str) -> bool:
    harnesses = entry.get("harnesses")
    if harnesses is None:
        return True
    if isinstance(harnesses, str):
        return harnesses == "*" or harnesses == harness_id
    if isinstance(harnesses, (list, tuple, set)):
        return "*" in harnesses or harness_id in harnesses
    return False


def _entry_events(entry: Mapping[str, Any]) -> list[str]:
    raw_ev = entry.get("event")
    if raw_ev is None:
        raw_ev = entry.get("events")
    if isinstance(raw_ev, str):
        return [raw_ev]
    if isinstance(raw_ev, (list, tuple)):
        return [ev for ev in raw_ev if isinstance(ev, str)]
    return []


def _resolve_capability_matcher(
    capability: str,
    manifest_caps: Mapping[str, Any],
) -> str:
    cap_entry = manifest_caps.get(capability)
    if isinstance(cap_entry, str):
        return cap_entry
    if isinstance(cap_entry, Mapping):
        cursor_val = cap_entry.get("cursor")
        if isinstance(cursor_val, str):
            return cursor_val
    return _DEFAULT_CAPABILITY_MATCHERS.get(capability, "")


def _extract_explicit_matcher(entry: Mapping[str, Any]) -> str | None:
    raw_matcher = entry.get("matcher")
    if isinstance(raw_matcher, Mapping):
        val = raw_matcher.get("cursor")
        if isinstance(val, str):
            return val
    elif isinstance(raw_matcher, str) and raw_matcher:
        return raw_matcher
    return None


class CursorAdapter(HarnessAdapter):
    """Concrete HarnessAdapter for Cursor Agents Window & Cloud."""

    harness_id = "cursor"

    def parse_input(
        self,
        raw: dict[str, Any],
        native_event: str,
        env: Mapping[str, str],
    ) -> CanonicalEvent:
        raw_dict: dict[str, Any] = dict(raw) if isinstance(raw, Mapping) else {}

        canonical_event = _NATIVE_TO_CANONICAL_EVENT.get(native_event)
        if canonical_event is None:
            fallback_name = _first_non_empty_str(raw_dict, "hook_event_name", "hookEventName")
            canonical_event = _NATIVE_TO_CANONICAL_EVENT.get(fallback_name)
        if canonical_event is None:
            raise ValueError(f"Unsupported Cursor hook event: {native_event!r}")

        session_id = _first_non_empty_str(raw_dict, "conversation_id", "session_id")
        cwd = _first_non_empty_str(raw_dict, "cwd")
        if not cwd:
            cwd = _first_list_str(raw_dict.get("workspace_roots"))
        if not cwd:
            env_cwd = env.get("CURSOR_PROJECT_DIR", "")
            cwd = env_cwd if isinstance(env_cwd, str) else ""

        transcript_path = _first_non_empty_str(raw_dict, "transcript_path")
        tool_use_id = _first_non_empty_str(raw_dict, "tool_use_id")
        tool_error = _first_non_empty_str(raw_dict, "error", "tool_error")
        tool_response = _extract_tool_response(raw_dict)
        subagent_context_type = _extract_subagent_context_type(raw_dict)

        raw_tool_input = raw_dict.get("tool_input")
        tool_input: Mapping[str, Any] = (
            raw_tool_input if isinstance(raw_tool_input, Mapping) else {}
        )
        native_tool = _first_non_empty_str(raw_dict, "tool_name")

        capability: Capability = "other"
        command = ""
        file_path = ""
        read_range: dict[str, int] = {}
        prompt = ""
        subagent_type = ""

        if native_event == "beforeShellExecution":
            capability = "shell"
            native_tool = native_tool or "Shell"
            command = _first_non_empty_str(raw_dict, "command") or _first_non_empty_str(
                tool_input, "command"
            )
        elif native_event == "beforeReadFile":
            capability = "file_read"
            native_tool = native_tool or "Read"
            file_path = _first_non_empty_str(raw_dict, "file_path", "path") or _first_non_empty_str(
                tool_input, "file_path", "path"
            )
            read_range = _extract_read_range(tool_input, raw_dict)
        elif native_event == "afterFileEdit":
            capability = "file_write"
            native_tool = native_tool or "Write"
            file_path = _first_non_empty_str(raw_dict, "file_path", "path") or _first_non_empty_str(
                tool_input, "file_path", "path"
            )
        elif native_event == "beforeMCPExecution":
            capability = "mcp"
            native_tool = native_tool or _first_non_empty_str(raw_dict, "mcp_tool") or "MCP"
        elif native_event == "subagentStart" or canonical_event == "subagent_start":
            capability = "subagent"
            native_tool = native_tool or "Task"
            prompt = _first_non_empty_str(raw_dict, "task", "prompt") or _first_non_empty_str(
                tool_input, "task", "prompt"
            )
            subagent_type = _first_non_empty_str(
                raw_dict, "subagent_type"
            ) or _first_non_empty_str(tool_input, "subagent_type")
        else:
            if native_tool in _SHELL_TOOLS:
                capability = "shell"
                command = _first_non_empty_str(tool_input, "command") or _first_non_empty_str(
                    raw_dict, "command"
                )
            elif native_tool in _FILE_READ_TOOLS:
                capability = "file_read"
                file_path = _first_non_empty_str(
                    tool_input, "file_path", "path"
                ) or _first_non_empty_str(raw_dict, "file_path", "path")
                read_range = _extract_read_range(tool_input, raw_dict)
            elif native_tool in _FILE_WRITE_TOOLS:
                capability = "file_write"
                file_path = _first_non_empty_str(
                    tool_input, "file_path", "path"
                ) or _first_non_empty_str(raw_dict, "file_path", "path")
            elif native_tool in _FILE_SEARCH_TOOLS:
                capability = "file_search"
                file_path = _first_non_empty_str(
                    tool_input, "path", "file_path"
                ) or _first_non_empty_str(raw_dict, "path", "file_path")
            elif native_tool in _SUBAGENT_TOOLS:
                capability = "subagent"
                prompt = _first_non_empty_str(tool_input, "task", "prompt") or _first_non_empty_str(
                    raw_dict, "task", "prompt"
                )
                subagent_type = _first_non_empty_str(
                    tool_input, "subagent_type"
                ) or _first_non_empty_str(raw_dict, "subagent_type")
            elif native_tool.startswith("MCP:") or native_tool.startswith("mcp__"):
                capability = "mcp"

        if canonical_event == "prompt_submit" and not prompt:
            prompt = _first_non_empty_str(raw_dict, "prompt", "user_prompt")

        session_source = (
            _first_non_empty_str(raw_dict, "source") if canonical_event == "session_start" else ""
        )
        continuation_active = (
            raw_dict.get("continuation_active") is True
            or raw_dict.get("stop_hook_active") is True
        )
        stop_reason = (
            _first_non_empty_str(raw_dict, "status", "reason", "stop_reason")
            if canonical_event == "stop"
            else ""
        )
        last_assistant_message = _first_non_empty_str(raw_dict, "last_assistant_message")

        return CanonicalEvent(
            harness=self.harness_id,
            event=canonical_event,
            session_id=session_id,
            cwd=cwd,
            transcript_path=transcript_path,
            capability=capability,
            native_tool=native_tool,
            command=command,
            file_path=file_path,
            prompt=prompt,
            subagent_type=subagent_type,
            workflow_script="",
            workflow_script_path="",
            session_source=session_source,
            invocation_num=None,
            continuation_active=continuation_active,
            fully_idle=False,
            tool_use_id=tool_use_id,
            tool_error=tool_error,
            tool_response=tool_response,
            read_range=read_range,
            last_assistant_message=last_assistant_message,
            stop_reason=stop_reason,
            subagent_context_type=subagent_context_type,
            compact_trigger="",
            raw=raw_dict,
        )

    def format_output(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        effective_action = (
            "allow" if (verdict.action == "deny" and verdict.mode == "observe") else verdict.action
        )

        if event.event == "pre_tool_use":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                return (
                    0,
                    _json_line(
                        {
                            "permission": "deny",
                            "user_message": reason,
                            "agent_message": reason,
                        }
                    ),
                    "",
                )

            if effective_action == "ask":
                reason = verdict.reason or verdict.context or "Confirmation required by hook policy."
                if verdict.context and verdict.context != reason:
                    enqueue_pending_context(verdict.context, ctx)
                return (
                    0,
                    _json_line(
                        {
                            "permission": "ask",
                            "user_message": reason,
                            "agent_message": reason,
                        }
                    ),
                    "",
                )

            if verdict.context:
                enqueue_pending_context(verdict.context, ctx)
            return 0, _json_line({"permission": "allow"}), ""

        if event.event == "post_tool_use":
            drained = drain_pending_context(ctx)
            parts: list[str] = list(drained)
            if verdict.context:
                parts.append(verdict.context)
            if parts:
                return 0, _json_line({"additional_context": "\n\n".join(parts)}), ""
            return 0, "{}\n", ""

        if event.event == "session_start":
            if verdict.context:
                return 0, _json_line({"additional_context": verdict.context}), ""
            return 0, "{}\n", ""

        if event.event == "subagent_start":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Subagent blocked by hook policy."
                return (
                    0,
                    _json_line(
                        {
                            "permission": "deny",
                            "user_message": reason,
                            "agent_message": reason,
                        }
                    ),
                    "",
                )
            if effective_action == "ask":
                reason = verdict.reason or verdict.context or "Approve subagent launch?"
                return (
                    0,
                    _json_line(
                        {
                            "permission": "ask",
                            "user_message": reason,
                            "agent_message": reason,
                        }
                    ),
                    "",
                )
            if verdict.context:
                return 0, _json_line({"additional_context": verdict.context}), ""
            return 0, "{}\n", ""

        if event.event == "prompt_submit":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Prompt blocked by hook policy."
                return 0, _json_line({"continue": False, "user_message": reason}), ""
            return 0, "{}\n", ""

        if event.event == "stop":
            if effective_action == "continue" and not event.continuation_active:
                reason = verdict.reason or verdict.context or "Continue requested by hook."
                return 0, _json_line({"followup_message": reason}), ""
            return 0, "{}\n", ""

        return 0, "{}\n", ""

    def tool_display_name(self, capability: Capability) -> str:
        return _TOOL_DISPLAY_NAMES.get(capability, "Tool")

    def generate_config(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, Any]:
        is_windows = isinstance(platform, str) and platform.lower() == "windows"

        raw_hooks = manifest.get("hooks")
        if not isinstance(raw_hooks, list):
            return {"version": 1, "hooks": {}}

        raw_caps = manifest.get("capabilities")
        manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}

        py_norm = _normalize_posix_path(python_exe)
        if is_windows:
            # Cursor runs hooks via PowerShell on Windows: quoted executables require `& `.
            py_cmd = f'& "{py_norm}"'
        else:
            py_cmd = f'"{py_norm}"' if " " in py_norm else py_norm
        dispatch_norm = f"{_normalize_posix_path(hooks_root).rstrip('/')}/dispatch.py"

        buckets: dict[tuple[str, str | None, str, str], dict[str, Any]] = {}

        for entry in raw_hooks:
            if not isinstance(entry, Mapping):
                continue
            if entry.get("enabled", True) is False:
                continue
            if not _matches_harness(entry, self.harness_id):
                continue

            raw_timeout = entry.get("timeout_sec")
            timeout_sec = (
                max(1, int(round(raw_timeout)))
                if isinstance(raw_timeout, (int, float)) and raw_timeout > 0
                else DEFAULT_TIMEOUT_SEC
            )
            fail_closed = entry.get("fail_mode") == "closed"

            group = entry.get("group")
            hook_id = entry.get("id")
            if isinstance(group, str) and group:
                target_kind, target_val = "group", group
            elif isinstance(hook_id, str) and hook_id:
                target_kind, target_val = "hook", hook_id
            else:
                target_kind, target_val = "all", ""

            caps_raw = entry.get("capabilities")
            caps_list: list[str] = []
            if isinstance(caps_raw, str):
                caps_list = [caps_raw]
            elif isinstance(caps_raw, (list, tuple)):
                caps_list = [c for c in caps_raw if isinstance(c, str)]

            for canon_ev in _entry_events(entry):
                native_ev = _CANONICAL_TO_NATIVE_EVENT.get(canon_ev)
                if native_ev is None:
                    continue

                explicit_matcher = _extract_explicit_matcher(entry)
                entry_matchers: list[str] = []

                if native_ev in _TOOL_EVENTS:
                    if explicit_matcher is not None:
                        entry_matchers.append(explicit_matcher)
                    else:
                        has_wildcard = "*" in caps_list
                        for cap in caps_list:
                            if cap == "*":
                                continue
                            resolved = _resolve_capability_matcher(cap, manifest_caps)
                            if resolved:
                                entry_matchers.append(resolved)
                        if caps_list and not has_wildcard and not entry_matchers:
                            continue

                resolved_matcher = _merge_matcher_tokens(entry_matchers)
                bucket_key = (
                    native_ev,
                    explicit_matcher if native_ev in _TOOL_EVENTS else None,
                    target_kind,
                    target_val,
                )
                bucket = buckets.get(bucket_key)
                if bucket is None:
                    bucket = {
                        "native_event": native_ev,
                        "matchers": [],
                        "target_kind": target_kind,
                        "target_val": target_val,
                        "timeout": timeout_sec,
                        "fail_closed": fail_closed,
                    }
                    buckets[bucket_key] = bucket
                else:
                    bucket["timeout"] = max(bucket["timeout"], timeout_sec)
                    bucket["fail_closed"] = bucket["fail_closed"] or fail_closed

                if resolved_matcher:
                    bucket["matchers"].append(resolved_matcher)

        hooks_out: dict[str, list[dict[str, Any]]] = {}
        for bucket in buckets.values():
            native_ev = bucket["native_event"]
            cmd_parts = [
                py_cmd,
                f'"{dispatch_norm}"',
                "--harness",
                self.harness_id,
                "--event",
                native_ev,
            ]
            if bucket["target_kind"] == "group":
                cmd_parts.extend(["--group", bucket["target_val"]])
            elif bucket["target_kind"] == "hook":
                cmd_parts.extend(["--hook", bucket["target_val"]])

            handler_obj: dict[str, Any] = {
                "command": " ".join(cmd_parts),
                "timeout": int(bucket["timeout"]),
            }
            matcher = _merge_matcher_tokens(bucket["matchers"])
            if matcher:
                handler_obj["matcher"] = matcher
            if bucket["fail_closed"]:
                handler_obj["failClosed"] = True

            hooks_out.setdefault(native_ev, []).append(handler_obj)

        return {"version": 1, "hooks": hooks_out}


__all__ = [
    "CursorAdapter",
    "DEFAULT_TIMEOUT_SEC",
]
