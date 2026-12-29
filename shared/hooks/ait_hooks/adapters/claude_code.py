"""ait_hooks.adapters.claude_code -- Claude Code ingress/egress/config adapter.

Intent:
    Purpose: Translate Claude Code v2.1.335 (plus PR #205 Grok compat payloads)
    hook stdin/env into `CanonicalEvent`, format merged `HookVerdict` values
    into Claude Code's exact exit-code / stdout / stderr wire contracts with
    zero foreign harness keys, supply native tool display names, and generate
    `~/.claude/settings.json` hook configuration entries from manifest v2.
    Scope: `ClaudeCodeAdapter` implementation only. NOT adapter registry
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
from ait_hooks.runtime import RuntimeContext

ADDITIONAL_CONTEXT_MAX_CHARS = 10_000
PRE_COMPACT_MAX_CHARS = 1_500
DEFAULT_TIMEOUT_SEC = 60

_NATIVE_TO_CANONICAL_EVENT: dict[str, EventType] = {
    "SessionStart": "session_start",
    "SessionEnd": "session_end",
    "SubagentStart": "subagent_start",
    "PreCompact": "pre_compact",
    "PostCompact": "post_compact",
    "PreToolUse": "pre_tool_use",
    "PostToolUse": "post_tool_use",
    "PostToolUseFailure": "post_tool_use",
    "Stop": "stop",
    "UserPromptSubmit": "prompt_submit",
    # Canonical pass-through names
    "session_start": "session_start",
    "session_end": "session_end",
    "subagent_start": "subagent_start",
    "pre_compact": "pre_compact",
    "post_compact": "post_compact",
    "pre_tool_use": "pre_tool_use",
    "post_tool_use": "post_tool_use",
    "stop": "stop",
    "prompt_submit": "prompt_submit",
}

_CANONICAL_TO_NATIVE_EVENT: dict[str, str] = {
    "session_start": "SessionStart",
    "session_end": "SessionEnd",
    "subagent_start": "SubagentStart",
    "pre_compact": "PreCompact",
    "post_compact": "PostCompact",
    "prompt_submit": "UserPromptSubmit",
    "pre_tool_use": "PreToolUse",
    "post_tool_use": "PostToolUse",
    "stop": "Stop",
}

_TOOL_DISPLAY_NAMES: dict[Capability, str] = {
    "shell": "Bash",
    "file_read": "Read",
    "file_write": "Write/Edit",
    "file_search": "Grep/Glob",
    "subagent": "Agent",
    "workflow": "Workflow",
    "mcp": "MCP",
    "other": "Tool",
}

_DEFAULT_CAPABILITY_MATCHERS: dict[str, str] = {
    "shell": "Bash|PowerShell",
    "file_read": "Read",
    "file_write": "Write|Edit",
    "file_search": "Grep|Glob",
    "subagent": "Agent|Task",
    "workflow": "Workflow|Execute",
    "mcp": "mcp__.*",
}

_POST_TOOL_USE_ALLOWED_TOKENS = frozenset({"Write", "Edit"})

_SHELL_TOOLS = frozenset({"Bash", "PowerShell", "run_terminal_command"})
_FILE_READ_TOOLS = frozenset({"Read", "read_file"})
_FILE_WRITE_TOOLS = frozenset({"Write", "Edit", "write", "search_replace"})
_FILE_SEARCH_TOOLS = frozenset({"Grep", "Glob", "grep"})
_SUBAGENT_TOOLS = frozenset({"Agent", "Task", "spawn_subagent"})
_WORKFLOW_TOOLS = frozenset({"Workflow", "Execute"})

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


def _extract_subagent_context_type(raw: Mapping[str, Any]) -> str:
    """Extract top-level subagentType/subagent_type strictly (null/"" -> "")."""
    for key in ("subagentType", "subagent_type"):
        val = raw.get(key)
        if isinstance(val, str) and val.strip():
            return val
    return ""


def _cap_text(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return text[:limit]


def _with_newline(text: str) -> str:
    if not text:
        return ""
    return text if text.endswith("\n") else text + "\n"


def _json_line(payload: dict[str, Any]) -> str:
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False) + "\n"


def _normalize_posix_path(path_or_str: str | Path) -> str:
    """Normalize any POSIX or Windows path string to forward slashes."""
    return str(path_or_str).replace("\\", "/")


def _merge_matcher_tokens(patterns: list[str]) -> str:
    """Join pipe-delimited matcher patterns while preserving order and deduplicating."""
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
    if isinstance(cap_entry, str) and cap_entry:
        return cap_entry
    if isinstance(cap_entry, Mapping):
        cc_val = cap_entry.get("claude-code")
        if isinstance(cc_val, str) and cc_val:
            return cc_val
    return _DEFAULT_CAPABILITY_MATCHERS.get(capability, "")


def _extract_explicit_matcher(entry: Mapping[str, Any], native_event: str) -> str | None:
    raw_matcher = entry.get("matcher")
    if isinstance(raw_matcher, Mapping):
        val = raw_matcher.get("claude-code")
        if isinstance(val, str):
            return val
    elif isinstance(raw_matcher, str) and raw_matcher:
        return raw_matcher
    if native_event == "SessionStart":
        src = entry.get("session_source")
        if isinstance(src, str) and src:
            return src
    return None


def _is_post_tool_use_write_edit_matcher(matcher: str) -> bool:
    """Return True iff matcher is strictly non-empty and restricted to Write/Edit."""
    if not matcher:
        return False
    parts = [tok.strip() for tok in matcher.split("|") if tok.strip()]
    if not parts:
        return False
    return all(tok in _POST_TOOL_USE_ALLOWED_TOKENS for tok in parts)


class ClaudeCodeAdapter(HarnessAdapter):
    """Concrete HarnessAdapter for Claude Code (v2.1.335 + PR #205 compat)."""

    harness_id = "claude-code"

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
            raise ValueError(f"Unsupported Claude Code hook event: {native_event!r}")

        raw_tool_input = raw_dict.get("tool_input")
        if not isinstance(raw_tool_input, Mapping):
            alt_tool_input = raw_dict.get("toolInput")
            raw_tool_input = alt_tool_input if isinstance(alt_tool_input, Mapping) else {}

        session_id = _first_non_empty_str(raw_dict, "session_id", "sessionId")
        if not session_id:
            env_sid = env.get("GROK_SESSION_ID", "")
            session_id = env_sid if isinstance(env_sid, str) else ""

        cwd = _first_non_empty_str(raw_dict, "cwd")
        if not cwd:
            env_cwd = env.get("CLAUDE_PROJECT_DIR", "")
            cwd = env_cwd if isinstance(env_cwd, str) else ""

        transcript_path = _first_non_empty_str(raw_dict, "transcript_path", "transcriptPath")
        tool_use_id = _first_non_empty_str(raw_dict, "tool_use_id", "toolUseId")
        tool_error = _first_non_empty_str(raw_dict, "error", "tool_error")
        tool_response = _extract_tool_response(raw_dict)
        subagent_context_type = _extract_subagent_context_type(raw_dict)

        native_tool = _first_non_empty_str(raw_dict, "tool_name", "toolName")
        capability: Capability = "other"
        command = ""
        file_path = ""
        read_range: dict[str, int] = {}
        prompt = ""
        subagent_type = ""
        workflow_script = ""
        workflow_script_path = ""

        if native_tool in _SHELL_TOOLS:
            capability = "shell"
            command = _first_non_empty_str(raw_tool_input, "command")
        elif native_tool in _FILE_READ_TOOLS:
            capability = "file_read"
            file_path = _first_non_empty_str(raw_tool_input, "file_path", "target_file", "path")
            read_range = _extract_read_range(raw_tool_input)
        elif native_tool in _FILE_WRITE_TOOLS:
            capability = "file_write"
            file_path = _first_non_empty_str(raw_tool_input, "file_path", "path")
        elif native_tool in _FILE_SEARCH_TOOLS:
            capability = "file_search"
            file_path = _first_non_empty_str(raw_tool_input, "path", "file_path")
        elif native_tool in _SUBAGENT_TOOLS:
            capability = "subagent"
            prompt = _first_non_empty_str(raw_tool_input, "prompt", "task")
            subagent_type = _first_non_empty_str(raw_tool_input, "subagent_type", "subagentType")
        elif native_tool in _WORKFLOW_TOOLS:
            capability = "workflow"
            workflow_script = _first_non_empty_str(raw_tool_input, "script", "code")
            workflow_script_path = _first_non_empty_str(raw_tool_input, "scriptPath", "script_path")
        elif native_tool.startswith("mcp__"):
            capability = "mcp"

        if canonical_event == "prompt_submit" and not prompt:
            prompt = _first_non_empty_str(raw_dict, "prompt", "user_prompt")

        if canonical_event == "subagent_start" and not subagent_type:
            subagent_type = _first_non_empty_str(raw_dict, "agent_type", "subagent_type", "subagentType")

        session_source = (
            _first_non_empty_str(raw_dict, "source") if canonical_event == "session_start" else ""
        )

        compact_trigger = ""
        if canonical_event == "pre_compact":
            compact_trigger = _first_non_empty_str(raw_dict, "trigger", "source")
        elif canonical_event == "post_compact":
            compact_trigger = _first_non_empty_str(raw_dict, "source", "trigger")

        continuation_active = (
            raw_dict.get("stop_hook_active") is True or raw_dict.get("stopHookActive") is True
        )
        last_assistant_message = _first_non_empty_str(
            raw_dict, "last_assistant_message", "lastAssistantMessage"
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
            subagent_type=subagent_type,
            workflow_script=workflow_script,
            workflow_script_path=workflow_script_path,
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
            compact_trigger=compact_trigger,
            raw=raw_dict,
        )

    def format_output(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        del ctx  # Claude Code formats all channels inline without pending-context queueing.

        effective_action = (
            "allow" if (verdict.action == "deny" and verdict.mode == "observe") else verdict.action
        )
        claude_style = verdict.metadata.get("claude_style", "") if isinstance(verdict.metadata, Mapping) else ""

        if event.event == "pre_tool_use":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                if claude_style == "permission_decision":
                    hso: dict[str, Any] = {
                        "hookEventName": "PreToolUse",
                        "permissionDecision": "deny",
                        "permissionDecisionReason": reason,
                    }
                    if verdict.context:
                        hso["additionalContext"] = _cap_text(
                            verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS
                        )
                    return 0, _json_line({"hookSpecificOutput": hso}), ""
                return 2, "", _with_newline(reason)

            if effective_action == "ask":
                hso_ask: dict[str, Any] = {
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "ask",
                }
                if verdict.reason:
                    hso_ask["permissionDecisionReason"] = verdict.reason
                if verdict.context:
                    hso_ask["additionalContext"] = _cap_text(
                        verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS
                    )
                if verdict.updated_input is not None:
                    hso_ask["updatedInput"] = verdict.updated_input
                return 0, _json_line({"hookSpecificOutput": hso_ask}), ""

            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                hso_obs: dict[str, Any] = {
                    "hookEventName": "PreToolUse",
                    "additionalContext": capped,
                }
                if verdict.updated_input is not None:
                    hso_obs["updatedInput"] = verdict.updated_input
                return 0, _json_line({"hookSpecificOutput": hso_obs}), _with_newline(capped)

            if verdict.updated_input is not None:
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "PreToolUse",
                                "updatedInput": verdict.updated_input,
                            }
                        }
                    ),
                    "",
                )
            return 0, "", ""

        if event.event in ("post_tool_use", "subagent_start"):
            if verdict.context:
                native_name = "PostToolUse" if event.event == "post_tool_use" else "SubagentStart"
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
                    _with_newline(capped),
                )
            return 0, "", ""

        if event.event == "prompt_submit":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Prompt blocked by hook policy."
                return 2, "", _with_newline(reason)
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "UserPromptSubmit",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    _with_newline(capped),
                )
            return 0, "", ""

        if event.event == "pre_compact":
            if not verdict.context:
                return 0, "", ""
            capped = _cap_text(verdict.context, PRE_COMPACT_MAX_CHARS)
            if not capped.endswith("\n") and len(capped) < PRE_COMPACT_MAX_CHARS:
                capped = capped + "\n"
            return 0, capped, ""

        if event.event == "post_compact":
            if not verdict.context:
                return 0, "", ""
            capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
            return 0, _with_newline(capped), ""

        if event.event == "session_start":
            if not verdict.context:
                return 0, "", ""
            capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
            if event.session_source == "compact" or claude_style == "additional_context":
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
            return 0, _with_newline(capped), ""

        if event.event == "stop":
            if effective_action in ("continue", "deny"):
                reason = verdict.reason or verdict.context or "Continue requested by hook."
                return 2, "", _with_newline(reason)
            return 0, "", ""

        return 0, "", ""

    def tool_display_name(self, capability: Capability) -> str:
        return _TOOL_DISPLAY_NAMES.get(capability, "Tool")

    def generate_config(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, Any]:
        del platform  # Forward-slash normalized command works on macOS, Linux, and Windows Git Bash.

        raw_hooks = manifest.get("hooks")
        if not isinstance(raw_hooks, list):
            return {"hooks": {}}

        raw_caps = manifest.get("capabilities")
        manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}

        py_norm = _normalize_posix_path(python_exe)
        py_cmd = f'"{py_norm}"' if " " in py_norm else py_norm
        dispatch_norm = f"{_normalize_posix_path(hooks_root).rstrip('/')}/dispatch.py"

        # Aggregate multiplexed entries preserving manifest insertion order.
        # Key: (native_event, explicit_matcher, target_kind, target_value)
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

            script = entry.get("script")
            is_legacy_workflow = isinstance(script, str) and "workflow-delegation-guard" in script

            for canon_ev in _entry_events(entry):
                native_ev = _CANONICAL_TO_NATIVE_EVENT.get(canon_ev)
                if native_ev is None:
                    continue

                explicit_matcher = _extract_explicit_matcher(entry, native_ev)
                entry_matchers: list[str] = []

                if explicit_matcher is not None:
                    entry_matchers.append(explicit_matcher)
                elif native_ev in ("PreToolUse", "PostToolUse"):
                    for cap in caps_list:
                        if cap == "*":
                            continue
                        resolved = _resolve_capability_matcher(cap, manifest_caps)
                        if resolved:
                            entry_matchers.append(resolved)
                    if not entry_matchers and native_ev == "PreToolUse" and is_legacy_workflow:
                        entry_matchers.append("Workflow|Execute")

                resolved_entry_matcher = _merge_matcher_tokens(entry_matchers)

                # Review Focus #6: strictly gate Claude Code PostToolUse to Write|Edit only!
                # Never emit blanket PostToolUse matcher "" or read-only tool matchers on Claude Code.
                if native_ev == "PostToolUse" and not _is_post_tool_use_write_edit_matcher(
                    resolved_entry_matcher
                ):
                    continue

                bucket_key = (native_ev, explicit_matcher, target_kind, target_val)
                bucket = buckets.get(bucket_key)
                if bucket is None:
                    bucket = {
                        "native_event": native_ev,
                        "matchers": [],
                        "target_kind": target_kind,
                        "target_val": target_val,
                        "timeout": timeout_sec,
                    }
                    buckets[bucket_key] = bucket
                else:
                    bucket["timeout"] = max(bucket["timeout"], timeout_sec)

                if resolved_entry_matcher:
                    bucket["matchers"].append(resolved_entry_matcher)

        hooks_out: dict[str, list[dict[str, Any]]] = {}
        for bucket in buckets.values():
            native_ev = bucket["native_event"]
            matcher = _merge_matcher_tokens(bucket["matchers"])

            if native_ev == "PostToolUse" and not _is_post_tool_use_write_edit_matcher(matcher):
                continue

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

            handler_entry = {
                "matcher": matcher,
                "hooks": [
                    {
                        "type": "command",
                        "command": " ".join(cmd_parts),
                        "timeout": int(bucket["timeout"]),
                    }
                ],
            }
            hooks_out.setdefault(native_ev, []).append(handler_entry)

        return {"hooks": hooks_out}


__all__ = [
    "ADDITIONAL_CONTEXT_MAX_CHARS",
    "ClaudeCodeAdapter",
    "DEFAULT_TIMEOUT_SEC",
    "PRE_COMPACT_MAX_CHARS",
]
