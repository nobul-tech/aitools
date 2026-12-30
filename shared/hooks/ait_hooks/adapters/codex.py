"""ait_hooks.adapters.codex -- OpenAI Codex CLI ingress/egress/config adapter.

Intent:
    Purpose: Translate OpenAI Codex CLI snake_case hook payloads (including
    multi-file `apply_patch` patch-text path extraction into `file_paths`/
    `file_path`, `Bash`, `spawn_agent`/`Agent`/`Task`, `mcp__*`, and
    `SubagentStart`/`PreCompact`/`PostCompact` lifecycle events) into
    `CanonicalEvent`, format merged `HookVerdict` values into Codex's exact
    wire contracts with zero foreign harness keys, supply native tool display
    names, and generate `~/.codex/hooks.json` (`description` + top-level
    `hooks`, `apply_patch|Edit|Write` and `spawn_agent|Agent|Task` matchers,
    both POSIX `command` and Windows `commandWindows` on every handler, and
    `SessionEnd` timeout clamped <= 3s).
    Scope: `CodexAdapter` implementation only. NOT adapter registry wiring
    (`adapters/__init__.py`) or other harnesses.
    Audience: `shared/hooks/dispatch.py`, `scripts/register-hooks.py`, and
    Tier-2 adapter tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import re
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.adapters.base import HarnessAdapter, extract_read_range, extract_tool_response
from ait_hooks.ir import CanonicalEvent, Capability, EventType, HookVerdict
from ait_hooks.runtime import RuntimeContext

ADDITIONAL_CONTEXT_MAX_CHARS = 10_000
DEFAULT_TIMEOUT_SEC = 60
SESSION_END_MAX_TIMEOUT_SEC = 3
DEFAULT_DESCRIPTION = "aitools managed hooks for Codex CLI"

_NATIVE_TO_CANONICAL_EVENT: dict[str, EventType] = {
    "SessionStart": "session_start",
    "SessionEnd": "session_end",
    "SubagentStart": "subagent_start",
    "PreCompact": "pre_compact",
    "PostCompact": "post_compact",
    "UserPromptSubmit": "prompt_submit",
    "PreModelRequest": "pre_model",
    "PreToolUse": "pre_tool_use",
    "PostToolUse": "post_tool_use",
    "PostToolUseFailure": "post_tool_use",
    "Stop": "stop",
    # Canonical pass-through names
    "session_start": "session_start",
    "session_end": "session_end",
    "subagent_start": "subagent_start",
    "pre_compact": "pre_compact",
    "post_compact": "post_compact",
    "prompt_submit": "prompt_submit",
    "pre_model": "pre_model",
    "pre_tool_use": "pre_tool_use",
    "post_tool_use": "post_tool_use",
    "stop": "stop",
}

_CANONICAL_TO_NATIVE_EVENT: dict[str, str] = {
    "session_start": "SessionStart",
    "session_end": "SessionEnd",
    "subagent_start": "SubagentStart",
    "pre_compact": "PreCompact",
    "post_compact": "PostCompact",
    "prompt_submit": "UserPromptSubmit",
    "pre_model": "PreModelRequest",
    "pre_tool_use": "PreToolUse",
    "post_tool_use": "PostToolUse",
    "stop": "Stop",
}

_TOOL_DISPLAY_NAMES: dict[Capability, str] = {
    "shell": "Bash",
    "file_read": "Read",
    "file_write": "apply_patch",
    "file_search": "Search",
    "subagent": "spawn_agent",
    "workflow": "Workflow",
    "mcp": "MCP",
    "other": "Tool",
}

_DEFAULT_CAPABILITY_MATCHERS: dict[str, str] = {
    "shell": "Bash",
    "file_read": "",
    "file_write": "apply_patch|Edit|Write",
    "file_search": "",
    "subagent": "spawn_agent|Agent|Task",
    "workflow": "",
    "mcp": "mcp__.*",
}

_SHELL_TOOLS = frozenset({"Bash", "shell", "local_shell", "exec_command"})
_FILE_READ_TOOLS = frozenset({"Read", "read_file"})
_FILE_WRITE_TOOLS = frozenset({"apply_patch", "Edit", "Write"})
_SUBAGENT_TOOLS = frozenset({"spawn_agent", "Agent", "Task"})

_PATCH_UPDATE_RE = re.compile(r"^\*\*\* Update File:\s*(.+)$")
_PATCH_ADD_RE = re.compile(r"^\*\*\* Add File:\s*(.+)$")
_PATCH_MOVE_RE = re.compile(r"^\*\*\* Move to:\s*(.+)$")
_PATCH_DELETE_RE = re.compile(r"^\*\*\* Delete File:\s*(.+)$")
_UNIFIED_PLUS_RE = re.compile(r"^\+\+\+\s+(.+)$")


def _first_non_empty_str(mapping: Mapping[str, Any], *keys: str) -> str:
    """Return the first non-empty string value among `keys`, else `""`."""
    for key in keys:
        val = mapping.get(key)
        if isinstance(val, str) and val:
            return val
    return ""


def _extract_subagent_context_type(raw: Mapping[str, Any]) -> str:
    for key in ("subagent_type", "subagentType"):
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
        codex_val = cap_entry.get("codex")
        if isinstance(codex_val, str):
            return codex_val
    return _DEFAULT_CAPABILITY_MATCHERS.get(capability, "")


def _extract_explicit_matcher(entry: Mapping[str, Any], native_event: str) -> str | None:
    raw_matcher = entry.get("matcher")
    if isinstance(raw_matcher, Mapping):
        val = raw_matcher.get("codex")
        if isinstance(val, str):
            return val
    elif isinstance(raw_matcher, str) and raw_matcher:
        return raw_matcher
    if native_event == "SessionStart":
        src = entry.get("session_source")
        if isinstance(src, str) and src:
            return src
    return None


def _clean_patch_path(raw_path: str, *, strip_b_prefix: bool = False) -> str:
    """Clean a candidate path extracted from an apply_patch or unified diff header."""
    cleaned = raw_path.split("\t", 1)[0].strip()
    if len(cleaned) >= 2 and cleaned[0] == '"' and cleaned[-1] == '"':
        cleaned = cleaned[1:-1]
    elif len(cleaned) >= 2 and cleaned[0] == "'" and cleaned[-1] == "'":
        cleaned = cleaned[1:-1]
    if strip_b_prefix and cleaned.startswith("b/"):
        cleaned = cleaned[2:]
    cleaned = cleaned.strip()
    if cleaned in ("", "/dev/null"):
        return ""
    return cleaned


def extract_apply_patch_file_paths(patch_text: str) -> tuple[str, ...]:
    """Extract all unique patched file paths from Codex `apply_patch` text in order.

    Supports `*** Update File:`, `*** Add File:`, `*** Move to:`, unified
    `+++ b/`, and shell-wrapped `apply_patch <<'EOF'` payloads. Explicitly
    ignores `*** Delete File:` targets, handles spaces in paths, replaces an
    updated path with its `*** Move to:` destination, and preserves unique
    encounter order.
    """
    if not isinstance(patch_text, str) or not patch_text:
        return ()

    lines = patch_text.splitlines()
    has_begin_patch = any(raw_line.rstrip() == "*** Begin Patch" for raw_line in lines)
    candidates: list[str] = []
    last_was_update = False

    for raw_line in lines:
        line = raw_line.rstrip("\r")

        if _PATCH_DELETE_RE.match(line):
            last_was_update = False
            continue

        m_upd = _PATCH_UPDATE_RE.match(line)
        if m_upd is not None:
            path = _clean_patch_path(m_upd.group(1))
            if path:
                candidates.append(path)
                last_was_update = True
            else:
                last_was_update = False
            continue

        m_move = _PATCH_MOVE_RE.match(line)
        if m_move is not None:
            dst = _clean_patch_path(m_move.group(1))
            if dst:
                if last_was_update and candidates:
                    candidates[-1] = dst
                else:
                    candidates.append(dst)
            last_was_update = False
            continue

        m_add = _PATCH_ADD_RE.match(line)
        if m_add is not None:
            path = _clean_patch_path(m_add.group(1))
            if path:
                candidates.append(path)
            last_was_update = False
            continue

        if not has_begin_patch:
            m_uni = _UNIFIED_PLUS_RE.match(line)
            if m_uni is not None:
                path = _clean_patch_path(m_uni.group(1), strip_b_prefix=True)
                if path:
                    candidates.append(path)
                last_was_update = False
                continue

    if not candidates:
        return ()

    seen: set[str] = set()
    unique: list[str] = []
    for cand in candidates:
        if cand not in seen:
            seen.add(cand)
            unique.append(cand)
    return tuple(unique)


def _select_primary_patch_path(paths: tuple[str, ...]) -> str:
    """Return the first `.sh` path in `paths`, else `paths[0]`, else `""`."""
    if not paths:
        return ""
    for cand in paths:
        if cand.replace("\\", "/").endswith(".sh"):
            return cand
    return paths[0]


def extract_apply_patch_file_path(patch_text: str) -> str:
    """Extract the primary patched file path from Codex `apply_patch` text.

    Backwards-compatible wrapper around `extract_apply_patch_file_paths()` that
    prefers `.sh` when multiple files are patched in one invocation.
    """
    return _select_primary_patch_path(extract_apply_patch_file_paths(patch_text))


class CodexAdapter(HarnessAdapter):
    """Concrete HarnessAdapter for OpenAI Codex CLI."""

    harness_id = "codex"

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
            raise ValueError(f"Unsupported Codex hook event: {native_event!r}")

        raw_tool_input = raw_dict.get("tool_input")
        tool_input: Mapping[str, Any] = (
            raw_tool_input if isinstance(raw_tool_input, Mapping) else {}
        )

        session_id = _first_non_empty_str(raw_dict, "session_id", "thread_id", "conversation_id")
        cwd = _first_non_empty_str(raw_dict, "cwd")
        if not cwd:
            env_cwd = env.get("CODEX_PROJECT_DIR", "")
            cwd = env_cwd if isinstance(env_cwd, str) else ""

        transcript_path = _first_non_empty_str(raw_dict, "transcript_path")
        tool_use_id = _first_non_empty_str(raw_dict, "tool_use_id", "call_id")
        tool_error = _first_non_empty_str(raw_dict, "error", "tool_error")
        tool_response = extract_tool_response(raw_dict)
        subagent_context_type = _extract_subagent_context_type(raw_dict)

        native_tool = _first_non_empty_str(raw_dict, "tool_name")
        capability: Capability = "other"
        command = ""
        file_path = ""
        file_paths: tuple[str, ...] = ()
        read_range: dict[str, int] = {}
        prompt = ""
        subagent_type = ""

        if native_tool in _SHELL_TOOLS:
            capability = "shell"
            raw_cmd = tool_input.get("command")
            if isinstance(raw_cmd, str):
                command = raw_cmd
            elif isinstance(raw_cmd, (list, tuple)):
                command = " ".join(str(part) for part in raw_cmd if isinstance(part, str))
        elif native_tool in _FILE_READ_TOOLS:
            capability = "file_read"
            file_path = _first_non_empty_str(tool_input, "file_path", "path")
            read_range = extract_read_range(tool_input)
        elif native_tool in _FILE_WRITE_TOOLS:
            capability = "file_write"
            file_path = _first_non_empty_str(tool_input, "file_path", "path")
            if file_path:
                file_paths = (file_path,)
            else:
                patch_text = _first_non_empty_str(tool_input, "command", "patch", "input")
                if not patch_text and native_tool == "apply_patch" and isinstance(raw_tool_input, str):
                    patch_text = raw_tool_input
                if patch_text:
                    file_paths = extract_apply_patch_file_paths(patch_text)
                    file_path = _select_primary_patch_path(file_paths)
        elif native_tool in _SUBAGENT_TOOLS:
            capability = "subagent"
            prompt = _first_non_empty_str(tool_input, "prompt", "message", "task")
            subagent_type = _first_non_empty_str(
                tool_input, "subagent_type", "agent_type", "subagentType"
            )
        elif native_tool.startswith("mcp__"):
            capability = "mcp"

        if canonical_event in ("prompt_submit", "pre_model") and not prompt:
            prompt = _first_non_empty_str(raw_dict, "prompt", "user_prompt")

        if canonical_event == "subagent_start":
            if not subagent_type:
                subagent_type = _first_non_empty_str(
                    raw_dict, "agent_type", "subagent_type", "subagentType"
                )
            if not subagent_context_type and subagent_type:
                subagent_context_type = subagent_type

        session_source = (
            _first_non_empty_str(raw_dict, "source") if canonical_event == "session_start" else ""
        )

        compact_trigger = ""
        if canonical_event == "pre_compact":
            compact_trigger = _first_non_empty_str(raw_dict, "trigger", "source")
        elif canonical_event == "post_compact":
            compact_trigger = _first_non_empty_str(raw_dict, "source", "trigger")

        continuation_active = raw_dict.get("stop_hook_active") is True
        last_assistant_message = _first_non_empty_str(raw_dict, "last_assistant_message")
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
            file_paths=file_paths,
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
            compact_trigger=compact_trigger,
            raw=raw_dict,
        )

    def format_output(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        del ctx  # Codex formats all channels inline.

        effective_action = (
            "allow" if (verdict.action == "deny" and verdict.mode == "observe") else verdict.action
        )
        style = (
            verdict.metadata.get("claude_style", "")
            if isinstance(verdict.metadata, Mapping)
            else ""
        )

        if event.event == "pre_tool_use":
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                if style == "permission_decision":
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
                return 0, _json_line({"hookSpecificOutput": hso_ask}), ""

            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "PreToolUse",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "", ""

        if event.event == "post_tool_use":
            if verdict.context:
                capped = _cap_text(verdict.context, ADDITIONAL_CONTEXT_MAX_CHARS)
                return (
                    0,
                    _json_line(
                        {
                            "hookSpecificOutput": {
                                "hookEventName": "PostToolUse",
                                "additionalContext": capped,
                            }
                        }
                    ),
                    "",
                )
            return 0, "", ""

        if event.event in ("prompt_submit", "pre_model"):
            native_name = "UserPromptSubmit" if event.event == "prompt_submit" else "PreModelRequest"
            if effective_action == "deny":
                reason = verdict.reason or verdict.context or "Blocked by hook policy."
                return 2, "", _with_newline(reason)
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
            return 0, "", ""

        if event.event in ("session_start", "subagent_start", "pre_compact", "post_compact"):
            if verdict.context:
                native_name = _CANONICAL_TO_NATIVE_EVENT[event.event]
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
            return 0, "", ""

        if event.event == "stop":
            if effective_action in ("continue", "deny") and not event.continuation_active:
                reason = verdict.reason or verdict.context or "Continue requested by hook."
                return 0, _json_line({"decision": "block", "reason": reason}), ""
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
        del platform  # Emits both POSIX `command` and Windows `commandWindows` on every handler.

        raw_hooks = manifest.get("hooks")
        if not isinstance(raw_hooks, list):
            return {"description": DEFAULT_DESCRIPTION, "hooks": {}}

        raw_caps = manifest.get("capabilities")
        manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}

        py_posix = _normalize_posix_path(python_exe)
        py_cmd_posix = f'"{py_posix}"' if " " in py_posix else py_posix
        dispatch_posix = f"{_normalize_posix_path(hooks_root).rstrip('/')}/dispatch.py"

        py_win = _normalize_windows_path(python_exe)
        py_cmd_win = f'"{py_win}"' if " " in py_win else py_win
        dispatch_win = f"{_normalize_windows_path(hooks_root).rstrip(chr(92))}\\dispatch.py"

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
                if isinstance(raw_timeout, (int, float))
                and not isinstance(raw_timeout, bool)
                and raw_timeout > 0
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

            for canon_ev in _entry_events(entry):
                native_ev = _CANONICAL_TO_NATIVE_EVENT.get(canon_ev)
                if native_ev is None:
                    continue

                explicit_matcher = _extract_explicit_matcher(entry, native_ev)
                entry_matchers: list[str] = []

                if native_ev in ("PreToolUse", "PostToolUse"):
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
                        "timeout": timeout_sec,
                    }
                    buckets[bucket_key] = bucket
                else:
                    bucket["timeout"] = max(bucket["timeout"], timeout_sec)

                if resolved_matcher:
                    bucket["matchers"].append(resolved_matcher)

        hooks_out: dict[str, list[dict[str, Any]]] = {}
        for bucket in buckets.values():
            native_ev = bucket["native_event"]
            matcher = _merge_matcher_tokens(bucket["matchers"])

            tail_args = ["--harness", self.harness_id, "--event", native_ev]
            if bucket["target_kind"] == "group":
                tail_args.extend(["--group", bucket["target_val"]])
            elif bucket["target_kind"] == "hook":
                tail_args.extend(["--hook", bucket["target_val"]])

            cmd_posix = " ".join([py_cmd_posix, f'"{dispatch_posix}"', *tail_args])
            cmd_win = " ".join([py_cmd_win, f'"{dispatch_win}"', *tail_args])

            timeout_val = int(bucket["timeout"])
            if native_ev == "SessionEnd":
                timeout_val = min(timeout_val, SESSION_END_MAX_TIMEOUT_SEC)

            hooks_out.setdefault(native_ev, []).append(
                {
                    "matcher": matcher,
                    "hooks": [
                        {
                            "type": "command",
                            "command": cmd_posix,
                            "commandWindows": cmd_win,
                            "timeout": timeout_val,
                        }
                    ],
                }
            )

        return {
            "description": DEFAULT_DESCRIPTION,
            "hooks": hooks_out,
        }


__all__ = [
    "ADDITIONAL_CONTEXT_MAX_CHARS",
    "CodexAdapter",
    "DEFAULT_DESCRIPTION",
    "DEFAULT_TIMEOUT_SEC",
    "SESSION_END_MAX_TIMEOUT_SEC",
    "extract_apply_patch_file_path",
    "extract_apply_patch_file_paths",
]
