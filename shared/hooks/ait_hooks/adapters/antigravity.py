"""ait_hooks.adapters.antigravity -- Antigravity ingress/egress/config adapter.

Intent:
    Purpose: Translate Antigravity camelCase protojson hook payloads into
    `CanonicalEvent`, format merged `HookVerdict` values into strict Antigravity
    protojson with exit code 0 and zero foreign harness keys (queueing
    `PreToolUse`/`PostToolUse` observe context for single-drain `PreInvocation`
    injection), supply native tool display names, and generate named-hook
    `hooks.json` entries (grouped tool events, flat lifecycle events).
    Scope: `AntigravityAdapter` implementation only. NOT adapter registry
    wiring (`adapters/__init__.py`) or other harnesses.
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
    "SessionStart": "session_start",
    "PreToolUse": "pre_tool_use",
    "PostToolUse": "post_tool_use",
    "PreInvocation": "pre_model",
    "PostInvocation": "post_model",
    "Stop": "stop",
    # Canonical pass-through names
    "session_start": "session_start",
    "pre_tool_use": "pre_tool_use",
    "post_tool_use": "post_tool_use",
    "pre_model": "pre_model",
    "prompt_submit": "prompt_submit",
    "post_model": "post_model",
    "stop": "stop",
}

_CANONICAL_TO_NATIVE_EVENT: dict[str, str] = {
    "session_start": "SessionStart",
    "pre_tool_use": "PreToolUse",
    "post_tool_use": "PostToolUse",
    "pre_model": "PreInvocation",
    "prompt_submit": "PreInvocation",
    "post_model": "PostInvocation",
    "stop": "Stop",
}

_GROUPED_TOOL_EVENTS: frozenset[str] = frozenset({"PreToolUse", "PostToolUse"})

_TOOL_DISPLAY_NAMES: dict[Capability, str] = {
    "shell": "run_command",
    "file_read": "read_file",
    "file_write": "write_file/edit_file",
    "file_search": "run_command (grep/find)",
    "subagent": "invoke_subagent",
    "workflow": "run_workflow",
    "mcp": "call_mcp_tool",
    "other": "tool",
}

_DEFAULT_CAPABILITY_MATCHERS: dict[str, str] = {
    "shell": "run_command",
    "file_read": "read_file",
    "file_write": "write_file|edit_file",
    "file_search": "",
    "subagent": "invoke_subagent",
    "workflow": "run_workflow",
    "mcp": "call_mcp_tool|mcp_.*",
}

_FILE_WRITE_TOOLS: frozenset[str] = frozenset({"write_file", "edit_file"})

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


def _extract_read_range(mapping: Mapping[str, Any]) -> dict[str, int]:
    """Extract non-bool non-negative integer read-range fields into normalized keys."""
    out: dict[str, int] = {}
    for norm_key, aliases in _READ_RANGE_KEY_MAP:
        for alias in aliases:
            val = mapping.get(alias)
            if isinstance(val, int) and not isinstance(val, bool) and val >= 0:
                out[norm_key] = val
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
    """Return the first non-empty string element of a list/tuple, else `""`."""
    if isinstance(value, (list, tuple)):
        for item in value:
            if isinstance(item, str) and item:
                return item
    return ""


def _json_line(payload: dict[str, Any]) -> str:
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False) + "\n"


def _normalize_posix_path(path_or_str: str | Path) -> str:
    return str(path_or_str).replace("\\", "/")


def _normalize_windows_path(path_or_str: str | Path) -> str:
    return str(path_or_str).replace("/", "\\")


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
        agy_val = cap_entry.get("antigravity")
        if isinstance(agy_val, str):
            return agy_val
    return _DEFAULT_CAPABILITY_MATCHERS.get(capability, "")


def _extract_explicit_matcher(entry: Mapping[str, Any]) -> str | None:
    raw_matcher = entry.get("matcher")
    if isinstance(raw_matcher, Mapping):
        val = raw_matcher.get("antigravity")
        if isinstance(val, str):
            return val
    elif isinstance(raw_matcher, str) and raw_matcher:
        return raw_matcher
    return None


def _artifact_scratch_dir(event: CanonicalEvent) -> Path | None:
    """Return `<artifactDirectoryPath>/scratch` when present in raw event payload."""
    if not isinstance(event.raw, Mapping):
        return None
    art_dir = event.raw.get("artifactDirectoryPath")
    if isinstance(art_dir, str) and art_dir.strip():
        return Path(art_dir) / "scratch"
    return None


def _extract_subagent_args(args: Mapping[str, Any]) -> tuple[str, str]:
    """Extract (prompt, subagent_type) defensively from flat or Subagents[] args."""
    prompt = _first_non_empty_str(args, "Prompt", "prompt")
    subagent_type = _first_non_empty_str(
        args, "TypeName", "typeName", "subagentType", "subagent_type"
    )
    if prompt and subagent_type:
        return prompt, subagent_type

    subagents = args.get("Subagents")
    if not isinstance(subagents, list):
        subagents = args.get("subagents")
    if isinstance(subagents, list):
        for item in subagents:
            if isinstance(item, Mapping):
                if not prompt:
                    prompt = _first_non_empty_str(item, "Prompt", "prompt")
                if not subagent_type:
                    subagent_type = _first_non_empty_str(
                        item, "TypeName", "typeName", "subagentType", "subagent_type"
                    )
                if prompt or subagent_type:
                    break
    return prompt, subagent_type


class AntigravityAdapter(HarnessAdapter):
    """Concrete HarnessAdapter for Antigravity (strict camelCase protojson)."""

    harness_id = "antigravity"

    def parse_input(
        self,
        raw: dict[str, Any],
        native_event: str,
        env: Mapping[str, str],
    ) -> CanonicalEvent:
        del env  # Antigravity passes all context fields via stdin camelCase JSON.
        raw_dict: dict[str, Any] = dict(raw) if isinstance(raw, Mapping) else {}

        canonical_event = _NATIVE_TO_CANONICAL_EVENT.get(native_event)
        if canonical_event is None:
            fallback_name = _first_non_empty_str(raw_dict, "hookEventName", "hook_event_name")
            canonical_event = _NATIVE_TO_CANONICAL_EVENT.get(fallback_name)
        if canonical_event is None:
            raise ValueError(f"Unsupported Antigravity hook event: {native_event!r}")

        session_id = _first_non_empty_str(raw_dict, "conversationId", "sessionId", "session_id")
        cwd = _first_non_empty_str(raw_dict, "cwd")
        if not cwd:
            cwd = _first_list_str(raw_dict.get("workspacePaths"))
        transcript_path = _first_non_empty_str(raw_dict, "transcriptPath", "transcript_path")
        tool_error = _first_non_empty_str(raw_dict, "error")
        tool_response = _extract_tool_response(raw_dict)

        raw_tool_call = raw_dict.get("toolCall")
        tool_call: Mapping[str, Any] = raw_tool_call if isinstance(raw_tool_call, Mapping) else {}
        tool_use_id = _first_non_empty_str(tool_call, "id") or _first_non_empty_str(
            raw_dict, "toolCallId", "tool_use_id"
        )
        native_tool = _first_non_empty_str(tool_call, "name")
        raw_args = tool_call.get("args")
        args: Mapping[str, Any] = raw_args if isinstance(raw_args, Mapping) else {}

        capability: Capability = "other"
        command = ""
        file_path = ""
        read_range: dict[str, int] = {}
        prompt = ""
        subagent_type = ""
        workflow_script = ""
        workflow_script_path = ""

        if native_tool == "run_command":
            capability = "shell"
            command = _first_non_empty_str(args, "CommandLine", "commandLine", "command")
        elif native_tool == "read_file":
            capability = "file_read"
            file_path = _first_non_empty_str(args, "Path", "path", "AbsolutePath")
            read_range = _extract_read_range(args)
        elif native_tool in _FILE_WRITE_TOOLS:
            capability = "file_write"
            file_path = _first_non_empty_str(args, "Path", "path", "TargetFile")
        elif native_tool == "invoke_subagent":
            capability = "subagent"
            prompt, subagent_type = _extract_subagent_args(args)
        elif native_tool == "run_workflow":
            capability = "workflow"
            workflow_script = _first_non_empty_str(args, "Script", "script")
            workflow_script_path = _first_non_empty_str(
                args, "ScriptPath", "scriptPath", "script_path"
            )
        elif native_tool == "call_mcp_tool" or native_tool.startswith("mcp_"):
            capability = "mcp"

        if canonical_event in ("pre_model", "prompt_submit") and not prompt:
            prompt = _first_non_empty_str(raw_dict, "lastUserInput", "prompt")

        raw_inv = raw_dict.get("invocationNum")
        invocation_num = (
            raw_inv if isinstance(raw_inv, int) and not isinstance(raw_inv, bool) else None
        )
        continuation_active = raw_dict.get("continuationActive") is True
        fully_idle = raw_dict.get("fullyIdle") is True
        stop_reason = (
            _first_non_empty_str(raw_dict, "terminationReason")
            if canonical_event == "stop"
            else ""
        )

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
            workflow_script=workflow_script,
            workflow_script_path=workflow_script_path,
            session_source="",
            invocation_num=invocation_num,
            continuation_active=continuation_active,
            fully_idle=fully_idle,
            tool_use_id=tool_use_id,
            tool_error=tool_error,
            tool_response=tool_response,
            read_range=read_range,
            last_assistant_message="",
            stop_reason=stop_reason,
            subagent_context_type="",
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
        fallback_dir = _artifact_scratch_dir(event)

        if event.event == "pre_tool_use":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                return 0, _json_line({"decision": "deny", "reason": reason}), ""

            if effective_action == "ask":
                payload: dict[str, Any] = {"decision": "ask"}
                if verdict.reason:
                    payload["reason"] = verdict.reason
                if verdict.updated_input is not None:
                    payload["overwrite"] = dict(verdict.updated_input)
                if verdict.context:
                    enqueue_pending_context(verdict.context, ctx, fallback_dir=fallback_dir)
                return 0, _json_line(payload), ""

            if verdict.context:
                enqueue_pending_context(verdict.context, ctx, fallback_dir=fallback_dir)
            allow_payload: dict[str, Any] = {"decision": "allow"}
            if verdict.updated_input is not None:
                allow_payload["overwrite"] = dict(verdict.updated_input)
            return 0, _json_line(allow_payload), ""

        if event.event == "post_tool_use":
            if verdict.context:
                enqueue_pending_context(verdict.context, ctx, fallback_dir=fallback_dir)
            return 0, "{}\n", ""

        if event.event == "session_start":
            if verdict.context:
                return (
                    0,
                    _json_line(
                        {"injectSteps": [{"systemMessage": {"systemMessage": verdict.context}}]}
                    ),
                    "",
                )
            return 0, "{}\n", ""

        if event.event in ("pre_model", "prompt_submit"):
            drained = drain_pending_context(ctx, fallback_dir=fallback_dir)
            messages: list[str] = list(drained)
            if verdict.context and event.invocation_num == 0:
                messages.append(verdict.context)

            steps: list[dict[str, Any]] = []
            if messages:
                steps.append({"systemMessage": {"systemMessage": "\n\n".join(messages)}})

            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                steps.append({"errorMessage": {"userMessage": reason}})
                return (
                    0,
                    _json_line({"injectSteps": steps, "terminationBehavior": "terminate"}),
                    "",
                )

            if steps:
                return 0, _json_line({"injectSteps": steps}), ""
            return 0, "{}\n", ""

        if event.event == "post_model":
            post_payload: dict[str, Any] = {}
            if verdict.context:
                post_payload["injectSteps"] = [
                    {"systemMessage": {"systemMessage": verdict.context}}
                ]
            if effective_action == "continue" and not event.continuation_active:
                post_payload["terminationBehavior"] = "force_continue"
            return 0, _json_line(post_payload), ""

        if event.event == "stop":
            if effective_action == "continue" and not event.continuation_active:
                reason = verdict.reason or verdict.context or "Continue requested by hook."
                return 0, _json_line({"decision": "continue", "reason": reason}), ""
            return 0, "{}\n", ""

        return 0, "{}\n", ""

    def tool_display_name(self, capability: Capability) -> str:
        return _TOOL_DISPLAY_NAMES.get(capability, "tool")

    def generate_config(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, Any]:
        raw_hooks = manifest.get("hooks")
        if not isinstance(raw_hooks, list):
            return {}

        raw_caps = manifest.get("capabilities")
        manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}

        is_windows = isinstance(platform, str) and platform.lower() == "windows"
        if is_windows:
            py_win = _normalize_windows_path(python_exe)
            # Avoid cmd.exe /c Rule 2 outer-quote stripping when multiple quoted tokens exist.
            py_cmd = f'call "{py_win}"' if " " in py_win else py_win
            dispatch_path = f"{_normalize_windows_path(hooks_root).rstrip(chr(92))}\\dispatch.py"
        else:
            py_posix = _normalize_posix_path(python_exe)
            py_cmd = f'"{py_posix}"' if " " in py_posix else py_posix
            dispatch_path = f"{_normalize_posix_path(hooks_root).rstrip('/')}/dispatch.py"

        # Aggregate per (named_hook_key, native_event, explicit_matcher, target_kind, target_val)
        buckets: dict[tuple[str, str, str | None, str, str], dict[str, Any]] = {}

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

            group = entry.get("group")
            hook_id = entry.get("id")
            if isinstance(group, str) and group:
                target_kind, target_val = "group", group
                named_key = f"aitools-{group}"
            elif isinstance(hook_id, str) and hook_id:
                target_kind, target_val = "hook", hook_id
                named_key = f"aitools-{hook_id}"
            else:
                target_kind, target_val = "all", ""
                named_key = "aitools-default"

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

                if native_ev in _GROUPED_TOOL_EVENTS:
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
                    named_key,
                    native_ev,
                    explicit_matcher if native_ev in _GROUPED_TOOL_EVENTS else None,
                    target_kind,
                    target_val,
                )
                bucket = buckets.get(bucket_key)
                if bucket is None:
                    bucket = {
                        "named_key": named_key,
                        "native_event": native_ev,
                        "matchers": [],
                        "target_kind": target_kind,
                        "target_val": target_val,
                        "timeout": timeout_sec,
                    }
                    buckets[bucket_key] = bucket
                else:
                    bucket["timeout"] = max(bucket["timeout"], timeout_sec)

                if resolved_matcher:
                    bucket["matchers"].append(resolved_matcher)

        config_out: dict[str, dict[str, Any]] = {}
        for bucket in buckets.values():
            named_key = bucket["named_key"]
            native_ev = bucket["native_event"]

            cmd_parts = [
                py_cmd,
                f'"{dispatch_path}"',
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
                "type": "command",
                "command": " ".join(cmd_parts),
                "timeout": int(bucket["timeout"]),
            }

            hook_spec = config_out.setdefault(named_key, {"enabled": True})
            if native_ev in _GROUPED_TOOL_EVENTS:
                matcher = _merge_matcher_tokens(bucket["matchers"])
                hook_spec.setdefault(native_ev, []).append(
                    {
                        "matcher": matcher,
                        "hooks": [handler_obj],
                    }
                )
            else:
                hook_spec.setdefault(native_ev, []).append(handler_obj)

        return config_out


__all__ = [
    "AntigravityAdapter",
    "DEFAULT_TIMEOUT_SEC",
]
