"""ait_hooks.adapters.gemini_cli -- Gemini CLI ingress/egress/config adapter.

Intent:
    Purpose: Translate Gemini CLI snake_case hook payloads (`BeforeTool`,
    `AfterTool`, `BeforeAgent`, `AfterAgent`, `BeforeModel`, `AfterModel`,
    `SessionStart`, `SessionEnd`) into `CanonicalEvent`, format merged
    `HookVerdict` values strictly obeying Gemini CLI's Golden Rule of Silence
    (single-line valid JSON on stdout, empty stderr, zero preamble, zero
    foreign harness keys), supply native tool display names, and generate
    `~/.gemini/settings.json` hook configuration with timeouts converted to
    milliseconds (`timeout_sec * 1000`, default `60000`).
    Scope: `GeminiCliAdapter` implementation only. NOT adapter registry wiring
    (`adapters/__init__.py`) or other harnesses.
    Audience: `shared/hooks/dispatch.py`, `scripts/register-hooks.py`, and
    Tier-2 adapter tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.adapters.base import HarnessAdapter
from ait_hooks.ir import CanonicalEvent, Capability, EventType, HookVerdict
from ait_hooks.runtime import RuntimeContext

ADDITIONAL_CONTEXT_MAX_CHARS = 10_000
DEFAULT_TIMEOUT_SEC = 60
DEFAULT_TIMEOUT_MS = DEFAULT_TIMEOUT_SEC * 1000

_NATIVE_TO_CANONICAL_EVENT: dict[str, EventType] = {
    "SessionStart": "session_start",
    "SessionEnd": "session_end",
    "BeforeAgent": "prompt_submit",
    "AfterAgent": "stop",
    "BeforeModel": "pre_model",
    "AfterModel": "post_model",
    "BeforeTool": "pre_tool_use",
    "AfterTool": "post_tool_use",
    # Canonical pass-through names
    "session_start": "session_start",
    "session_end": "session_end",
    "prompt_submit": "prompt_submit",
    "pre_model": "pre_model",
    "post_model": "post_model",
    "pre_tool_use": "pre_tool_use",
    "post_tool_use": "post_tool_use",
    "stop": "stop",
}

_CANONICAL_TO_NATIVE_EVENT: dict[str, str] = {
    "session_start": "SessionStart",
    "session_end": "SessionEnd",
    "prompt_submit": "BeforeAgent",
    "pre_model": "BeforeModel",
    "post_model": "AfterModel",
    "pre_tool_use": "BeforeTool",
    "post_tool_use": "AfterTool",
    "stop": "AfterAgent",
}

_TOOL_DISPLAY_NAMES: dict[Capability, str] = {
    "shell": "run_shell_command",
    "file_read": "read_file",
    "file_write": "write_file/replace",
    "file_search": "grep_search/glob",
    "subagent": "subagent",
    "workflow": "workflow",
    "mcp": "MCP",
    "other": "tool",
}

_DEFAULT_CAPABILITY_MATCHERS: dict[str, str] = {
    "shell": "run_shell_command",
    "file_read": "read_file",
    "file_write": "write_file|replace",
    "file_search": "grep_search|glob",
    "subagent": "",
    "workflow": "",
    "mcp": "mcp_.*",
}

_SHELL_TOOLS = frozenset({"run_shell_command"})
_FILE_READ_TOOLS = frozenset({"read_file"})
_FILE_WRITE_TOOLS = frozenset({"write_file", "replace"})
_FILE_SEARCH_TOOLS = frozenset({"grep_search", "glob"})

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


def _cap_text(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return text[:limit]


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
        gem_val = cap_entry.get("gemini-cli")
        if isinstance(gem_val, str):
            return gem_val
    return _DEFAULT_CAPABILITY_MATCHERS.get(capability, "")


def _extract_explicit_matcher(entry: Mapping[str, Any], native_event: str) -> str | None:
    raw_matcher = entry.get("matcher")
    if isinstance(raw_matcher, Mapping):
        val = raw_matcher.get("gemini-cli")
        if isinstance(val, str):
            return val
    elif isinstance(raw_matcher, str) and raw_matcher:
        return raw_matcher
    if native_event == "SessionStart":
        src = entry.get("session_source")
        if isinstance(src, str) and src:
            return src
    return None


class GeminiCliAdapter(HarnessAdapter):
    """Concrete HarnessAdapter for Gemini CLI (millisecond timeouts, Golden Rule of Silence)."""

    harness_id = "gemini-cli"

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
            raise ValueError(f"Unsupported Gemini CLI hook event: {native_event!r}")

        raw_tool_input = raw_dict.get("tool_input")
        tool_input: Mapping[str, Any] = (
            raw_tool_input if isinstance(raw_tool_input, Mapping) else {}
        )

        session_id = _first_non_empty_str(raw_dict, "session_id", "sessionId")
        cwd = _first_non_empty_str(raw_dict, "cwd")
        if not cwd:
            env_cwd = env.get("GEMINI_PROJECT_DIR", "")
            cwd = env_cwd if isinstance(env_cwd, str) else ""

        transcript_path = _first_non_empty_str(raw_dict, "transcript_path", "transcriptPath")
        tool_use_id = _first_non_empty_str(raw_dict, "tool_use_id", "call_id")
        tool_error = _first_non_empty_str(raw_dict, "error", "tool_error")
        tool_response = _extract_tool_response(raw_dict)

        native_tool = _first_non_empty_str(raw_dict, "tool_name")
        capability: Capability = "other"
        command = ""
        file_path = ""
        read_range: dict[str, int] = {}
        prompt = ""

        if native_tool in _SHELL_TOOLS:
            capability = "shell"
            command = _first_non_empty_str(tool_input, "command")
        elif native_tool in _FILE_READ_TOOLS:
            capability = "file_read"
            file_path = _first_non_empty_str(tool_input, "file_path", "path")
            read_range = _extract_read_range(tool_input)
        elif native_tool in _FILE_WRITE_TOOLS:
            capability = "file_write"
            file_path = _first_non_empty_str(tool_input, "file_path", "path")
        elif native_tool in _FILE_SEARCH_TOOLS:
            capability = "file_search"
            file_path = _first_non_empty_str(tool_input, "dir_path", "path", "file_path")
        elif native_tool.startswith("mcp_"):
            capability = "mcp"

        if canonical_event in ("prompt_submit", "pre_model") and not prompt:
            prompt = _first_non_empty_str(raw_dict, "prompt", "user_prompt")

        session_source = (
            _first_non_empty_str(raw_dict, "source") if canonical_event == "session_start" else ""
        )
        continuation_active = raw_dict.get("stop_hook_active") is True
        last_assistant_message = _first_non_empty_str(
            raw_dict, "prompt_response", "last_assistant_message"
        )
        stop_reason = (
            _first_non_empty_str(raw_dict, "reason", "stop_reason")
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
            subagent_type="",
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
        """Format output under Gemini CLI's Golden Rule of Silence.

        Always exits 0 with strictly single-line valid JSON on stdout and empty stderr.
        """
        del ctx  # Gemini CLI formats all channels inline.

        effective_action = (
            "allow" if (verdict.action == "deny" and verdict.mode == "observe") else verdict.action
        )

        if event.event == "pre_tool_use":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                return 0, _json_line({"decision": "deny", "reason": reason}), ""
            if effective_action == "ask":
                payload: dict[str, Any] = {"decision": "ask"}
                if verdict.reason:
                    payload["reason"] = verdict.reason
                return 0, _json_line(payload), ""
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "BeforeTool",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "{}\n", ""

        if event.event == "post_tool_use":
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "AfterTool",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "{}\n", ""

        if event.event in ("prompt_submit", "pre_model"):
            native_name = "BeforeAgent" if event.event == "prompt_submit" else "BeforeModel"
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                return 0, _json_line({"decision": "deny", "reason": reason}), ""
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": native_name,
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "{}\n", ""

        if event.event == "post_model":
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "AfterModel",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "{}\n", ""

        if event.event == "session_start":
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "SessionStart",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "{}\n", ""

        if event.event == "stop":
            if effective_action in ("continue", "deny") and not event.continuation_active:
                reason = verdict.reason or verdict.context or "Continue requested by hook."
                return 0, _json_line({"decision": "deny", "reason": reason}), ""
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
        del platform  # Forward-slash normalized command works across POSIX and Windows.

        raw_hooks = manifest.get("hooks")
        if not isinstance(raw_hooks, list):
            return {"hooks": {}}

        raw_caps = manifest.get("capabilities")
        manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}

        py_norm = _normalize_posix_path(python_exe)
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
            timeout_ms = (
                max(1, int(round(raw_timeout * 1000)))
                if isinstance(raw_timeout, (int, float))
                and not isinstance(raw_timeout, bool)
                and raw_timeout > 0
                else DEFAULT_TIMEOUT_MS
            )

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

                explicit_matcher = _extract_explicit_matcher(entry, native_ev)
                entry_matchers: list[str] = []

                if native_ev in ("BeforeTool", "AfterTool"):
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
                elif explicit_matcher is not None:
                    entry_matchers.append(explicit_matcher)

                resolved_matcher = _merge_matcher_tokens(entry_matchers)
                bucket_key = (native_ev, explicit_matcher, target_kind, target_val)
                bucket = buckets.get(bucket_key)
                if bucket is None:
                    bucket = {
                        "native_event": native_ev,
                        "matchers": [],
                        "target_kind": target_kind,
                        "target_val": target_val,
                        "timeout_ms": timeout_ms,
                    }
                    buckets[bucket_key] = bucket
                else:
                    bucket["timeout_ms"] = max(bucket["timeout_ms"], timeout_ms)

                if resolved_matcher:
                    bucket["matchers"].append(resolved_matcher)

        hooks_out: dict[str, list[dict[str, Any]]] = {}
        for bucket in buckets.values():
            native_ev = bucket["native_event"]
            matcher = _merge_matcher_tokens(bucket["matchers"])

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

            hooks_out.setdefault(native_ev, []).append(
                {
                    "matcher": matcher,
                    "hooks": [
                        {
                            "type": "command",
                            "command": " ".join(cmd_parts),
                            "timeout": int(bucket["timeout_ms"]),
                        }
                    ],
                }
            )

        return {"hooks": hooks_out}


__all__ = [
    "ADDITIONAL_CONTEXT_MAX_CHARS",
    "DEFAULT_TIMEOUT_MS",
    "DEFAULT_TIMEOUT_SEC",
    "GeminiCliAdapter",
]
