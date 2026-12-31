"""ait_hooks.lib.pre_emit -- RFC-0017 FIG-0017-11 5-step pre-emission validation pipeline.

Intent:
    Purpose: Validate and sanitize every hook wire response emitted by
    `shared/hooks/dispatch.py` before writing to stdout/stderr, adapting
    RFC-0017 `FIG-0017-11` / `REQ-HEN-018` and `REQ-HOK-608` into pure
    Python 3.10+ stdlib:
      Step 1: UTF-8 encoding validation & lossy-safe surrogate/byte repair;
      Step 2: Strip NUL (U+0000), C0/C1/DEL control chars (preserving \\n and
              \\t), and all 24 RFC-0007 REQ-HRN-108 Unicode bidirectional and
              invisible formatting characters (both raw and JSON-escaped);
      Step 3: Strict RFC 8259 JSON & per-harness adapter wire-contract
              validation across all 7 supported harnesses (e.g. Antigravity
              strict protojson, Gemini CLI Golden Rule of Silence);
      Step 4: Per-harness wire byte-cap enforcement with deterministic
              UTF-8-safe truncation and `[truncated]` marker;
      Step 5: Fail-open safe fallback emission on any schema, serialization,
              byte-cap, or unexpected internal failure with sanitized error
              logging (zero secret/PII/home-path leaks).
    Scope: Pre-emission wire validation, sanitization, truncation, and fallback
    only. NOT ingress parsing (`adapters/`), hook execution (`registry.py`), or
    log file rotation (`runtime.py`).
    Audience: `shared/hooks/dispatch.py`, adapter tests, and
    `tests/hooks/test-ait-hooks-pre-emit.py`.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import copy
import json
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Literal

from ait_hooks.runtime import (
    ALL_UNSAFE_CODEPOINTS as _ALL_UNSAFE_CODEPOINTS,
    BIDI_INVISIBLE_CODEPOINTS,
    UNSAFE_CONTROL_CODEPOINTS,
    UNSAFE_STRIP_TABLE as _STRIP_TRANSLATION_TABLE,
    RuntimeContext,
    log_hook,
    sanitize_for_log,
)

PreEmitOutcome = Literal["ok", "sanitized", "truncated", "fallback"]

TRUNCATION_MARKER = "[truncated]"
_MARKER_JSON_BYTES = len(json.dumps(TRUNCATION_MARKER, ensure_ascii=False).encode("utf-8"))
DEFAULT_MAX_BYTES = 16_384

# Per-harness wire byte caps (bytes per emitted stream). Chosen above all
# legitimate adapter context budgets (e.g. 10,000-char additionalContext + JSON
# envelope) while keeping wire responses strictly bounded against OS pipe or
# harness silent-truncation limits.
HARNESS_BYTE_CAPS: dict[str, int] = {
    "antigravity": 16_384,
    "claude-code": 16_384,
    "cursor": 16_384,
    "grok-tui": 16_384,
    "codex": 12_288,
    "gemini-cli": 16_384,
    "opencode": 16_384,
}

# Structural / enum JSON fields that must never be mutated by byte-cap truncation.
_PROTECTED_JSON_KEYS: frozenset[str] = frozenset(
    {
        "action",
        "decision",
        "permission",
        "hookEventName",
        "permissionDecision",
        "terminationBehavior",
        "continue",
        "overwrite",
        "updatedInput",
        "updated_input",
    }
)

_HSO_ALLOWED_KEYS: frozenset[str] = frozenset(
    {
        "hookEventName",
        "permissionDecision",
        "permissionDecisionReason",
        "additionalContext",
        "updatedInput",
    }
)
_HSO_PERMISSION_DECISIONS: frozenset[str] = frozenset({"allow", "deny", "ask"})

_AGY_PRE_TOOL_DECISIONS: frozenset[str] = frozenset({"allow", "deny", "ask", "force_ask"})
_AGY_STOP_DECISIONS: frozenset[str] = frozenset({"continue", "allow", "stop"})
_AGY_TERM_BEHAVIORS: frozenset[str] = frozenset({"terminate", "force_continue"})
_CURSOR_PERMISSIONS: frozenset[str] = frozenset({"allow", "deny", "ask"})
_GROK_DECISIONS: frozenset[str] = frozenset({"allow", "deny", "ask"})
_CODEX_STOP_DECISIONS: frozenset[str] = frozenset({"block", "allow"})
_GEMINI_DECISIONS: frozenset[str] = frozenset({"allow", "deny", "ask"})
_GEMINI_STOP_DECISIONS: frozenset[str] = frozenset({"deny", "allow"})
_OPENCODE_ACTIONS: frozenset[str] = frozenset({"allow", "deny", "ask", "continue"})

_STRICT_PLAIN_TEXT_EVENTS_CLAUDE_GROK: frozenset[str] = frozenset(
    {"pre_compact", "post_compact"}
)
_DUAL_MODE_EVENTS_CLAUDE_GROK: frozenset[str] = frozenset({"session_start"})
_JSON_ASCII_WS = " \t\n\r"
_KNOWN_HARNESSES: frozenset[str] = frozenset(HARNESS_BYTE_CAPS.keys())


@dataclass(frozen=True)
class PreEmitResult:
    """Result of executing the 5-step pre-emission validation pipeline."""

    exit_code: int
    stdout: str
    stderr: str
    outcome: PreEmitOutcome
    steps_triggered: tuple[str, ...] = ()
    error_reason: str = ""


def _reject_json_constant(const: str) -> Any:
    raise ValueError(f"non-standard JSON constant not allowed: {const}")


def _no_duplicate_keys_hook(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    obj: dict[str, Any] = {}
    for key, val in pairs:
        if key in obj:
            raise ValueError(f"duplicate JSON object key: {key!r}")
        obj[key] = val
    return obj


def _json_str_bytes(value: str) -> int:
    return len(json.dumps(value, ensure_ascii=False).encode("utf-8"))


def _serialize_json_line(obj: Mapping[str, Any]) -> str:
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False, allow_nan=False) + "\n"


def _has_unsafe_char_or_surrogate(text: str) -> bool:
    for ch in text:
        code = ord(ch)
        if code in _ALL_UNSAFE_CODEPOINTS or 0xD800 <= code <= 0xDFFF:
            return True
    return False


def sanitize_utf8(value: str | bytes) -> tuple[str, bool]:
    """Step 1: Validate UTF-8 encoding and repair lone surrogates or invalid bytes lossy-safely."""
    if isinstance(value, bytes):
        try:
            return value.decode("utf-8", errors="strict"), False
        except UnicodeDecodeError:
            return value.decode("utf-8", errors="replace"), True
    if not isinstance(value, str):
        raise TypeError(f"expected str or bytes, got {type(value).__name__}")
    try:
        value.encode("utf-8", errors="strict")
        return value, False
    except UnicodeEncodeError:
        repaired = "".join("\ufffd" if 0xD800 <= ord(ch) <= 0xDFFF else ch for ch in value)
        return repaired, True


def strip_unsafe_chars(text: str) -> tuple[str, bool]:
    """Step 2: Strip NUL, C0/C1/DEL controls (preserving \\n and \\t), and all 24 bidi/invisible chars."""
    if not text:
        return text, False
    cleaned = text.translate(_STRIP_TRANSLATION_TABLE)
    return cleaned, cleaned != text


def _sanitize_json_values(
    value: Any,
) -> tuple[Any, bool, bool]:
    """Recursively run Step 1 + Step 2 over decoded JSON string values.

    Returns `(cleaned_value, utf8_repaired, chars_stripped)`.
    """
    if isinstance(value, str):
        s1, rep = sanitize_utf8(value)
        s2, stripped = strip_unsafe_chars(s1)
        return s2, rep, stripped
    if isinstance(value, list):
        out_list: list[Any] = []
        any_rep = False
        any_strip = False
        for item in value:
            c_item, rep, stripped = _sanitize_json_values(item)
            out_list.append(c_item)
            any_rep = any_rep or rep
            any_strip = any_strip or stripped
        return out_list, any_rep, any_strip
    if isinstance(value, dict):
        out_dict: dict[str, Any] = {}
        any_rep = False
        any_strip = False
        for k, v in value.items():
            c_val, rep, stripped = _sanitize_json_values(v)
            out_dict[k] = c_val
            any_rep = any_rep or rep
            any_strip = any_strip or stripped
        return out_dict, any_rep, any_strip
    return value, False, False


def _check_json_keys_safe(value: Any) -> str | None:
    """Reject any JSON object key containing control/bidi chars or surrogates (anti-smuggling)."""
    if isinstance(value, dict):
        for k, v in value.items():
            if not isinstance(k, str) or _has_unsafe_char_or_surrogate(k):
                return "JSON object key contains disallowed control/bidi/surrogate character"
            err = _check_json_keys_safe(v)
            if err is not None:
                return err
    elif isinstance(value, list):
        for item in value:
            err = _check_json_keys_safe(item)
            if err is not None:
                return err
    return None


def _validate_hook_specific_output(hso: Any, harness: str) -> str | None:
    if not isinstance(hso, dict):
        return f"{harness} hookSpecificOutput must be a JSON object"
    unknown = sorted(set(hso.keys()) - _HSO_ALLOWED_KEYS)
    if unknown:
        return f"{harness} hookSpecificOutput has unknown key(s): {', '.join(unknown)}"
    if "hookEventName" in hso and not isinstance(hso["hookEventName"], str):
        return f"{harness} hookSpecificOutput.hookEventName must be a string"
    if "permissionDecision" in hso:
        pd = hso["permissionDecision"]
        if not isinstance(pd, str) or pd not in _HSO_PERMISSION_DECISIONS:
            return f"{harness} invalid hookSpecificOutput.permissionDecision"
    if "permissionDecisionReason" in hso and not isinstance(hso["permissionDecisionReason"], str):
        return f"{harness} hookSpecificOutput.permissionDecisionReason must be a string"
    if "additionalContext" in hso and not isinstance(hso["additionalContext"], str):
        return f"{harness} hookSpecificOutput.additionalContext must be a string"
    if "updatedInput" in hso and not isinstance(hso["updatedInput"], dict):
        return f"{harness} hookSpecificOutput.updatedInput must be a JSON object"
    return None


def _validate_antigravity_inject_steps(steps: Any) -> str | None:
    if not isinstance(steps, list):
        return "antigravity injectSteps must be a JSON array"
    for idx, step in enumerate(steps):
        if not isinstance(step, dict) or len(step) != 1:
            return (
                f"antigravity injectSteps[{idx}] must be a JSON object with exactly one "
                "oneof field (systemMessage or errorMessage)"
            )
        unknown = sorted(set(step.keys()) - {"systemMessage", "errorMessage"})
        if unknown:
            return f"antigravity injectSteps[{idx}] has unknown key(s): {', '.join(unknown)}"
        if "systemMessage" in step:
            sm = step["systemMessage"]
            if not isinstance(sm, dict) or set(sm.keys()) != {"systemMessage"} or not isinstance(sm["systemMessage"], str):
                return f"antigravity injectSteps[{idx}].systemMessage has invalid shape"
        if "errorMessage" in step:
            em = step["errorMessage"]
            if not isinstance(em, dict) or set(em.keys()) != {"userMessage"} or not isinstance(em["userMessage"], str):
                return f"antigravity injectSteps[{idx}].errorMessage has invalid shape"
    return None


def _validate_antigravity_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    if event == "pre_tool_use":
        allowed = {"decision", "reason", "overwrite"}
        unknown = sorted(keys - allowed)
        if unknown:
            return f"unknown top-level key(s) for antigravity/pre_tool_use: {', '.join(unknown)}"
        decision = obj.get("decision")
        if not isinstance(decision, str) or decision not in _AGY_PRE_TOOL_DECISIONS:
            return "antigravity/pre_tool_use requires valid decision (allow|deny|ask|force_ask)"
        if "reason" in obj and not isinstance(obj["reason"], str):
            return "antigravity/pre_tool_use reason must be a string"
        if "overwrite" in obj and not isinstance(obj["overwrite"], dict):
            return "antigravity/pre_tool_use overwrite must be a JSON object"
        return None

    if event == "post_tool_use":
        if keys:
            return f"unknown top-level key(s) for antigravity/post_tool_use: {', '.join(sorted(keys))}"
        return None

    if event == "session_start":
        unknown = sorted(keys - {"injectSteps"})
        if unknown:
            return f"unknown top-level key(s) for antigravity/session_start: {', '.join(unknown)}"
        if "injectSteps" in obj:
            return _validate_antigravity_inject_steps(obj["injectSteps"])
        return None

    if event in ("pre_model", "prompt_submit", "post_model"):
        unknown = sorted(keys - {"injectSteps", "terminationBehavior"})
        if unknown:
            return f"unknown top-level key(s) for antigravity/{event}: {', '.join(unknown)}"
        if "injectSteps" in obj:
            err = _validate_antigravity_inject_steps(obj["injectSteps"])
            if err is not None:
                return err
        if "terminationBehavior" in obj:
            tb = obj["terminationBehavior"]
            if not isinstance(tb, str) or tb not in _AGY_TERM_BEHAVIORS:
                return f"antigravity/{event} invalid terminationBehavior"
        return None

    if event == "stop":
        unknown = sorted(keys - {"decision", "reason"})
        if unknown:
            return f"unknown top-level key(s) for antigravity/stop: {', '.join(unknown)}"
        if "decision" in obj:
            dec = obj["decision"]
            if not isinstance(dec, str) or dec not in _AGY_STOP_DECISIONS:
                return "antigravity/stop invalid decision"
        if "reason" in obj and not isinstance(obj["reason"], str):
            return "antigravity/stop reason must be a string"
        return None

    if keys:
        return f"unknown top-level key(s) for antigravity/{event}: {', '.join(sorted(keys))}"
    return None


def _validate_cursor_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    if event == "pre_tool_use":
        unknown = sorted(keys - {"permission", "user_message", "agent_message"})
        if unknown:
            return f"unknown top-level key(s) for cursor/pre_tool_use: {', '.join(unknown)}"
        perm = obj.get("permission")
        if not isinstance(perm, str) or perm not in _CURSOR_PERMISSIONS:
            return "cursor/pre_tool_use requires valid permission (allow|deny|ask)"
        for field in ("user_message", "agent_message"):
            if field in obj and not isinstance(obj[field], str):
                return f"cursor/pre_tool_use {field} must be a string"
        return None

    if event in ("post_tool_use", "session_start"):
        unknown = sorted(keys - {"additional_context"})
        if unknown:
            return f"unknown top-level key(s) for cursor/{event}: {', '.join(unknown)}"
        if "additional_context" in obj and not isinstance(obj["additional_context"], str):
            return f"cursor/{event} additional_context must be a string"
        return None

    if event == "subagent_start":
        unknown = sorted(keys - {"permission", "user_message", "agent_message", "additional_context"})
        if unknown:
            return f"unknown top-level key(s) for cursor/subagent_start: {', '.join(unknown)}"
        if "permission" in obj:
            perm = obj["permission"]
            if not isinstance(perm, str) or perm not in _CURSOR_PERMISSIONS:
                return "cursor/subagent_start invalid permission"
        for field in ("user_message", "agent_message", "additional_context"):
            if field in obj and not isinstance(obj[field], str):
                return f"cursor/subagent_start {field} must be a string"
        return None

    if event == "prompt_submit":
        unknown = sorted(keys - {"continue", "user_message"})
        if unknown:
            return f"unknown top-level key(s) for cursor/prompt_submit: {', '.join(unknown)}"
        if "continue" in obj and not isinstance(obj["continue"], bool):
            return "cursor/prompt_submit continue must be a boolean"
        if "user_message" in obj and not isinstance(obj["user_message"], str):
            return "cursor/prompt_submit user_message must be a string"
        return None

    if event == "stop":
        unknown = sorted(keys - {"followup_message"})
        if unknown:
            return f"unknown top-level key(s) for cursor/stop: {', '.join(unknown)}"
        if "followup_message" in obj and not isinstance(obj["followup_message"], str):
            return "cursor/stop followup_message must be a string"
        return None

    if keys:
        return f"unknown top-level key(s) for cursor/{event}: {', '.join(sorted(keys))}"
    return None


def _validate_claude_code_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    if not keys:
        return None
    if event in ("pre_tool_use", "post_tool_use", "subagent_start", "prompt_submit", "session_start"):
        unknown = sorted(keys - {"hookSpecificOutput"})
        if unknown:
            return f"unknown top-level key(s) for claude-code/{event}: {', '.join(unknown)}"
        return _validate_hook_specific_output(obj["hookSpecificOutput"], "claude-code")
    return f"unknown top-level key(s) for claude-code/{event}: {', '.join(sorted(keys))}"


def _validate_grok_tui_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    if not keys:
        return None
    if event in ("pre_tool_use", "prompt_submit"):
        unknown = sorted(keys - {"decision", "reason", "hookSpecificOutput"})
        if unknown:
            return f"unknown top-level key(s) for grok-tui/{event}: {', '.join(unknown)}"
        if "decision" in obj:
            dec = obj["decision"]
            if not isinstance(dec, str) or dec not in _GROK_DECISIONS:
                return f"grok-tui/{event} invalid decision"
        if "reason" in obj and not isinstance(obj["reason"], str):
            return f"grok-tui/{event} reason must be a string"
        if "hookSpecificOutput" in obj:
            return _validate_hook_specific_output(obj["hookSpecificOutput"], "grok-tui")
        return None
    if event in ("post_tool_use", "subagent_start", "session_start"):
        unknown = sorted(keys - {"hookSpecificOutput"})
        if unknown:
            return f"unknown top-level key(s) for grok-tui/{event}: {', '.join(unknown)}"
        return _validate_hook_specific_output(obj["hookSpecificOutput"], "grok-tui")
    return f"unknown top-level key(s) for grok-tui/{event}: {', '.join(sorted(keys))}"


def _validate_codex_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    if not keys:
        return None
    if event in (
        "pre_tool_use",
        "post_tool_use",
        "prompt_submit",
        "pre_model",
        "session_start",
        "subagent_start",
        "pre_compact",
        "post_compact",
    ):
        unknown = sorted(keys - {"hookSpecificOutput"})
        if unknown:
            return f"unknown top-level key(s) for codex/{event}: {', '.join(unknown)}"
        return _validate_hook_specific_output(obj["hookSpecificOutput"], "codex")
    if event == "stop":
        unknown = sorted(keys - {"decision", "reason"})
        if unknown:
            return f"unknown top-level key(s) for codex/stop: {', '.join(unknown)}"
        if "decision" in obj:
            dec = obj["decision"]
            if not isinstance(dec, str) or dec not in _CODEX_STOP_DECISIONS:
                return "codex/stop invalid decision"
        if "reason" in obj and not isinstance(obj["reason"], str):
            return "codex/stop reason must be a string"
        return None
    return f"unknown top-level key(s) for codex/{event}: {', '.join(sorted(keys))}"


def _validate_gemini_cli_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    if not keys:
        return None
    if event in ("pre_tool_use", "prompt_submit", "pre_model"):
        unknown = sorted(keys - {"decision", "reason", "hookSpecificOutput"})
        if unknown:
            return f"unknown top-level key(s) for gemini-cli/{event}: {', '.join(unknown)}"
        if "decision" in obj:
            dec = obj["decision"]
            if not isinstance(dec, str) or dec not in _GEMINI_DECISIONS:
                return f"gemini-cli/{event} invalid decision"
        if "reason" in obj and not isinstance(obj["reason"], str):
            return f"gemini-cli/{event} reason must be a string"
        if "hookSpecificOutput" in obj:
            return _validate_hook_specific_output(obj["hookSpecificOutput"], "gemini-cli")
        return None
    if event in ("post_tool_use", "post_model", "session_start"):
        unknown = sorted(keys - {"hookSpecificOutput"})
        if unknown:
            return f"unknown top-level key(s) for gemini-cli/{event}: {', '.join(unknown)}"
        return _validate_hook_specific_output(obj["hookSpecificOutput"], "gemini-cli")
    if event == "stop":
        unknown = sorted(keys - {"decision", "reason"})
        if unknown:
            return f"unknown top-level key(s) for gemini-cli/stop: {', '.join(unknown)}"
        if "decision" in obj:
            dec = obj["decision"]
            if not isinstance(dec, str) or dec not in _GEMINI_STOP_DECISIONS:
                return "gemini-cli/stop invalid decision"
        if "reason" in obj and not isinstance(obj["reason"], str):
            return "gemini-cli/stop reason must be a string"
        return None
    return f"unknown top-level key(s) for gemini-cli/{event}: {', '.join(sorted(keys))}"


def _validate_opencode_schema(event: str, obj: dict[str, Any]) -> str | None:
    keys = set(obj.keys())
    allowed = {"action", "reason", "context", "updated_input"}
    unknown = sorted(keys - allowed)
    if unknown:
        return f"unknown top-level key(s) for opencode/{event}: {', '.join(unknown)}"
    action = obj.get("action")
    if not isinstance(action, str) or action not in _OPENCODE_ACTIONS:
        return f"opencode/{event} requires valid action (allow|deny|ask|continue)"
    if "reason" in obj and not isinstance(obj["reason"], str):
        return f"opencode/{event} reason must be a string"
    if "context" in obj and not isinstance(obj["context"], str):
        return f"opencode/{event} context must be a string"
    if "updated_input" in obj and not isinstance(obj["updated_input"], dict):
        return f"opencode/{event} updated_input must be a JSON object"
    return None


def fail_open_fallback(harness: str, event: str) -> tuple[int, str, str]:
    """Step 5 helper: Return the static pre-validated fail-open response for `(harness, event)`."""
    if harness == "antigravity":
        if event == "pre_tool_use":
            return 0, '{"decision":"allow"}\n', ""
        return 0, "{}\n", ""
    if harness == "cursor":
        if event == "pre_tool_use":
            return 0, '{"permission":"allow"}\n', ""
        return 0, "{}\n", ""
    if harness == "opencode":
        return 0, '{"action":"allow"}\n', ""
    if harness == "gemini-cli":
        return 0, "{}\n", ""
    if harness in ("claude-code", "grok-tui", "codex"):
        return 0, "", ""
    return 0, "{}\n", ""


def truncate_utf8_bytes(
    text: str,
    max_bytes: int,
    marker: str = TRUNCATION_MARKER,
) -> tuple[str, bool]:
    """Truncate `text` deterministically to `<= max_bytes` UTF-8 bytes without splitting code points.

    Preserves a trailing newline (`\\n`) when the original text ended with one.
    """
    if max_bytes <= 0:
        return "", bool(text)
    raw_bytes = text.encode("utf-8", errors="strict")
    if len(raw_bytes) <= max_bytes:
        return text, False

    trailing_nl = "\n" if text.endswith("\n") else ""
    body = text[:-1] if trailing_nl else text
    suffix = marker + trailing_nl
    suffix_bytes = suffix.encode("utf-8", errors="strict")

    if len(suffix_bytes) > max_bytes:
        # Degenerate tiny budget: slice marker itself cleanly at a UTF-8 boundary.
        m_bytes = marker.encode("utf-8", errors="strict")
        end = min(len(m_bytes), max_bytes)
        if end < len(m_bytes):
            while end > 0 and (m_bytes[end] & 0xC0) == 0x80:
                end -= 1
        return m_bytes[:end].decode("utf-8", errors="strict"), True

    prefix_budget = max_bytes - len(suffix_bytes)
    body_bytes = body.encode("utf-8", errors="strict")
    end = min(len(body_bytes), prefix_budget)
    if end < len(body_bytes):
        while end > 0 and (body_bytes[end] & 0xC0) == 0x80:
            end -= 1
    prefix = body_bytes[:end].decode("utf-8", errors="strict")
    return prefix + suffix, True


def _collect_truncatable_leaves(obj: Any) -> list[tuple[dict[str, Any], str]]:
    """Return `(parent_dict, key)` pairs for truncatable string fields inside a JSON wire payload."""
    leaves: list[tuple[dict[str, Any], str]] = []

    def _walk(node: Any) -> None:
        if isinstance(node, dict):
            for k, v in node.items():
                if k in _PROTECTED_JSON_KEYS:
                    continue
                if isinstance(v, str):
                    leaves.append((node, k))
                elif isinstance(v, (dict, list)):
                    _walk(v)
        elif isinstance(node, list):
            for item in node:
                if isinstance(item, (dict, list)):
                    _walk(item)

    _walk(obj)
    return leaves


def _shrink_single_leaf_to_fit(
    root_obj: dict[str, Any],
    parent: dict[str, Any],
    key: str,
    max_bytes: int,
) -> bool:
    """Binary-search the maximum UTF-8-safe prefix + `[truncated]` for `parent[key]` fitting `max_bytes`."""
    orig = parent[key]
    orig_bytes = orig.encode("utf-8", errors="strict")

    def _make_val(byte_cut: int) -> str:
        end = byte_cut
        if end < len(orig_bytes):
            while end > 0 and (orig_bytes[end] & 0xC0) == 0x80:
                end -= 1
        return orig_bytes[:end].decode("utf-8", errors="strict") + TRUNCATION_MARKER

    parent[key] = TRUNCATION_MARKER
    if len(_serialize_json_line(root_obj).encode("utf-8")) > max_bytes:
        return False

    lo = 0
    hi = len(orig_bytes)
    best_val = TRUNCATION_MARKER
    while lo <= hi:
        mid = (lo + hi) // 2
        cand = _make_val(mid)
        parent[key] = cand
        wire_len = len(_serialize_json_line(root_obj).encode("utf-8"))
        if wire_len <= max_bytes:
            best_val = cand
            lo = mid + 1
        else:
            hi = mid - 1

    parent[key] = best_val
    return True


def _truncate_json_str_to_budget(text: str, max_json_bytes: int) -> str:
    """Binary-search largest UTF-8-safe prefix + `[truncated]` whose JSON encoding fits `max_json_bytes`."""
    if _json_str_bytes(text) <= max_json_bytes:
        return text
    if max_json_bytes <= _MARKER_JSON_BYTES:
        return TRUNCATION_MARKER
    orig_bytes = text.encode("utf-8", errors="strict")
    lo = 0
    hi = len(orig_bytes)
    best = TRUNCATION_MARKER
    while lo <= hi:
        mid = (lo + hi) // 2
        end = mid
        if end < len(orig_bytes):
            while end > 0 and (orig_bytes[end] & 0xC0) == 0x80:
                end -= 1
        cand = orig_bytes[:end].decode("utf-8", errors="strict") + TRUNCATION_MARKER
        if _json_str_bytes(cand) <= max_json_bytes:
            best = cand
            lo = mid + 1
        else:
            hi = mid - 1
    return best


def enforce_byte_cap(
    harness: str,
    event: str,
    stdout: str,
    stderr: str,
    parsed_json: dict[str, Any] | None,
    *,
    max_bytes: int | None = None,
) -> tuple[str, str, bool, str | None]:
    """Step 4: Enforce per-harness wire byte cap on stdout and stderr deterministically.

    Returns `(new_stdout, new_stderr, truncated, error_reason)`.
    """
    del event
    cap = max_bytes if max_bytes is not None else HARNESS_BYTE_CAPS.get(harness, DEFAULT_MAX_BYTES)
    if cap <= 0:
        return stdout, stderr, False, f"invalid wire byte cap: {cap}"

    out_truncated = False
    err_truncated = False
    new_stdout = stdout
    new_stderr = stderr

    # 1. Enforce byte cap on stderr (always plain text)
    if stderr and len(stderr.encode("utf-8")) > cap:
        new_stderr, err_truncated = truncate_utf8_bytes(stderr, cap)

    # 2. Enforce byte cap on stdout
    if stdout and len(stdout.encode("utf-8")) > cap:
        if parsed_json is None:
            new_stdout, out_truncated = truncate_utf8_bytes(stdout, cap)
        else:
            # First try lossless JSON compaction (e.g., pretty-printed payload fitting <= cap)
            compact = _serialize_json_line(parsed_json)
            if len(compact.encode("utf-8")) <= cap:
                return compact, new_stderr, err_truncated, None

            working = copy.deepcopy(parsed_json)
            leaves = _collect_truncatable_leaves(working)
            if not leaves:
                return stdout, new_stderr, False, f"{harness} JSON payload exceeds {cap}-byte cap with no truncatable fields"

            # Only leaves longer than the serialized marker can actually shrink;
            # never inflate a shorter leaf (e.g. "ok") into a longer "[truncated]".
            shrinkable = [
                (p_dict, p_key)
                for p_dict, p_key in leaves
                if _json_str_bytes(p_dict[p_key]) > _MARKER_JSON_BYTES
            ]

            probe = copy.deepcopy(working)
            for p_dict, p_key in _collect_truncatable_leaves(probe):
                if _json_str_bytes(p_dict[p_key]) > _MARKER_JSON_BYTES:
                    p_dict[p_key] = TRUNCATION_MARKER
            min_wire = len(_serialize_json_line(probe).encode("utf-8"))
            if min_wire > cap or not shrinkable:
                return (
                    stdout,
                    new_stderr,
                    False,
                    f"{harness} JSON envelope ({min_wire} B) exceeds wire byte cap ({cap} B)",
                )

            # Water-filling fair allocation in JSON-serialized bytes:
            # small shrinkable leaves keep their full content while larger leaves
            # share remaining budget equally (accounting for JSON escape expansion).
            fixed_wire = min_wire - (_MARKER_JSON_BYTES * len(shrinkable))
            remaining_budget = cap - fixed_wire
            by_size = sorted(shrinkable, key=lambda pair: _json_str_bytes(pair[0][pair[1]]))
            for idx, (p_dict, p_key) in enumerate(by_size):
                rem_count = len(by_size) - idx
                share = remaining_budget // rem_count
                cur_json_len = _json_str_bytes(p_dict[p_key])
                if cur_json_len <= share:
                    remaining_budget -= cur_json_len
                else:
                    shrunk = _truncate_json_str_to_budget(p_dict[p_key], max(_MARKER_JSON_BYTES, share))
                    if shrunk != p_dict[p_key]:
                        p_dict[p_key] = shrunk
                        out_truncated = True
                    remaining_budget -= _json_str_bytes(p_dict[p_key])

            # Defensive fallback if serialized length still exceeds cap
            serialized = _serialize_json_line(working)
            if len(serialized.encode("utf-8")) > cap:
                by_desc = sorted(
                    shrinkable,
                    key=lambda pair: _json_str_bytes(pair[0][pair[1]]),
                    reverse=True,
                )
                for p_dict, p_key in by_desc:
                    if len(_serialize_json_line(working).encode("utf-8")) <= cap:
                        break
                    if _shrink_single_leaf_to_fit(working, p_dict, p_key, cap):
                        out_truncated = True
                        break
                    p_dict[p_key] = TRUNCATION_MARKER
                    out_truncated = True
                serialized = _serialize_json_line(working)

            if len(serialized.encode("utf-8")) > cap:
                return stdout, new_stderr, False, f"{harness} JSON payload could not fit within {cap} bytes"
            new_stdout = serialized

    return new_stdout, new_stderr, (out_truncated or err_truncated), None


def validate_and_sanitize(
    harness: str,
    event: str,
    exit_code: int,
    stdout: str,
    stderr: str,
    *,
    ctx: RuntimeContext | None = None,
    max_bytes: int | None = None,
    strict_schema: bool = True,
    expect_json: bool | None = None,
    home: Path | str | None = None,
) -> PreEmitResult:
    """Execute the 5-step RFC-0017 FIG-0017-11 pre-emission validation pipeline."""
    effective_home = home if home is not None else (ctx.home if ctx is not None else None)
    steps: list[str] = []

    def _do_fallback(reason: str) -> PreEmitResult:
        fb_rc, fb_out, fb_err = fail_open_fallback(harness, event)
        sanitized_reason = sanitize_for_log(reason, home=effective_home)
        fb_steps = tuple([*steps, "step5_fallback"])
        if ctx is not None:
            log_hook(
                "hook-dispatch",
                "error",
                f"pre-emit fallback for {harness}/{event}: {sanitized_reason}",
                ctx,
            )
        return PreEmitResult(
            exit_code=fb_rc,
            stdout=fb_out,
            stderr=fb_err,
            outcome="fallback",
            steps_triggered=fb_steps,
            error_reason=sanitized_reason,
        )

    try:
        if isinstance(exit_code, bool) or not isinstance(exit_code, int):
            return _do_fallback(f"invalid exit code type: {type(exit_code).__name__}")

        # --- Step 1: UTF-8 encoding validation & lossy-safe repair ---
        out_s1, out_rep = sanitize_utf8(stdout)
        err_s1, err_rep = sanitize_utf8(stderr)
        utf8_repaired = out_rep or err_rep

        # --- Step 2 (stderr — always plain text) ---
        err_s2, err_strip = strip_unsafe_chars(err_s1)
        chars_stripped = err_strip

        # --- Step 3 (exit code / stderr / JSON framing & schema validation) ---
        enforce_harness_schema = strict_schema and harness in _KNOWN_HARNESSES
        if enforce_harness_schema:
            if harness in ("antigravity", "cursor", "gemini-cli", "opencode"):
                if exit_code != 0:
                    return _do_fallback(f"{harness} requires exit code 0, got {exit_code}")
                if err_s1:
                    return _do_fallback(f"{harness} requires empty stderr")
            elif harness in ("claude-code", "grok-tui", "codex"):
                if exit_code not in (0, 2):
                    return _do_fallback(f"{harness} invalid exit code {exit_code}")

        parsed_json: dict[str, Any] | None = None
        stripped_s1 = out_s1.strip(_JSON_ASCII_WS)
        must_be_json_obj = enforce_harness_schema and harness in (
            "antigravity",
            "cursor",
            "gemini-cli",
            "opencode",
        )
        is_strict_plain_event = (
            enforce_harness_schema
            and harness in ("claude-code", "grok-tui")
            and event in _STRICT_PLAIN_TEXT_EVENTS_CLAUDE_GROK
        )
        is_dual_mode_event = (
            enforce_harness_schema
            and harness in ("claude-code", "grok-tui")
            and event in _DUAL_MODE_EVENTS_CLAUDE_GROK
        )

        should_parse_json = False
        if must_be_json_obj:
            should_parse_json = True
        elif expect_json is True:
            should_parse_json = True
        elif expect_json is False or is_strict_plain_event:
            should_parse_json = False
        elif stripped_s1:
            if is_dual_mode_event or not enforce_harness_schema:
                should_parse_json = stripped_s1.startswith("{")
            else:
                should_parse_json = True

        normalized_wire = False
        if should_parse_json:
            # Parse untouched post-Step-1 JSON BEFORE stripping raw chars so raw
            # bidi/control key smuggling, RFC 8259 raw C0 violations, and non-RFC-8259
            # Unicode whitespace (\u2028/\u2029/\x85/\xa0/BOM) are strictly rejected.
            if not stripped_s1:
                return _do_fallback(f"{harness}/{event} requires non-empty JSON object on stdout")
            try:
                loaded = json.loads(
                    out_s1,
                    parse_constant=_reject_json_constant,
                    object_pairs_hook=_no_duplicate_keys_hook,
                )
            except (json.JSONDecodeError, ValueError) as exc:
                return _do_fallback(f"invalid JSON on stdout for {harness}/{event}: {exc}")
            if not isinstance(loaded, dict):
                return _do_fallback(
                    f"expected JSON object on stdout for {harness}/{event}, got {type(loaded).__name__}"
                )

            key_err = _check_json_keys_safe(loaded)
            if key_err is not None:
                return _do_fallback(key_err)

            # Recursively run Step 1 + Step 2 on decoded JSON string values
            # (catches both raw bidi/C1 and JSON-escaped \u0000, \u0007, \r, \ud800, \u202e)
            cleaned_obj, json_rep, json_strip = _sanitize_json_values(loaded)
            if json_rep:
                utf8_repaired = True
            if json_strip:
                chars_stripped = True
            parsed_json = cleaned_obj

            if enforce_harness_schema:
                schema_err: str | None = None
                if harness == "antigravity":
                    schema_err = _validate_antigravity_schema(event, parsed_json)
                elif harness == "cursor":
                    schema_err = _validate_cursor_schema(event, parsed_json)
                elif harness == "claude-code":
                    schema_err = _validate_claude_code_schema(event, parsed_json)
                elif harness == "grok-tui":
                    schema_err = _validate_grok_tui_schema(event, parsed_json)
                elif harness == "codex":
                    schema_err = _validate_codex_schema(event, parsed_json)
                elif harness == "gemini-cli":
                    schema_err = _validate_gemini_cli_schema(event, parsed_json)
                elif harness == "opencode":
                    schema_err = _validate_opencode_schema(event, parsed_json)
                if schema_err is not None:
                    return _do_fallback(schema_err)

            if json_rep or json_strip:
                out_s2 = _serialize_json_line(parsed_json)
            else:
                # Strip any remaining structural-whitespace control chars (e.g. CR \r)
                out_s2, ws_strip = strip_unsafe_chars(out_s1)
                if ws_strip:
                    chars_stripped = True
                if harness in ("gemini-cli", "opencode"):
                    compact_line = _serialize_json_line(parsed_json)
                    if out_s2 != compact_line:
                        out_s2 = compact_line
                        normalized_wire = True
        else:
            # Plain-text stdout: run Step 2 directly
            out_s2, out_strip = strip_unsafe_chars(out_s1)
            if out_strip:
                chars_stripped = True

        if utf8_repaired:
            steps.append("step1_utf8")
        if chars_stripped:
            steps.append("step2_strip_chars")
        if normalized_wire:
            steps.append("step3_normalize")

        # --- Step 4: Per-harness wire byte-cap enforcement ---
        out_s4, err_s4, truncated, cap_err = enforce_byte_cap(
            harness,
            event,
            out_s2,
            err_s2,
            parsed_json,
            max_bytes=max_bytes,
        )
        if cap_err is not None:
            return _do_fallback(cap_err)
        compacted_wire = (not truncated) and (out_s4 != out_s2)
        if compacted_wire:
            steps.append("step4_compact")
        if truncated:
            steps.append("step4_truncate")

        # Final UTF-8 integrity verification
        out_s4.encode("utf-8", errors="strict")
        err_s4.encode("utf-8", errors="strict")

        outcome: PreEmitOutcome
        if truncated:
            outcome = "truncated"
        elif utf8_repaired or chars_stripped or normalized_wire or compacted_wire:
            outcome = "sanitized"
        else:
            outcome = "ok"

        return PreEmitResult(
            exit_code=exit_code,
            stdout=out_s4,
            stderr=err_s4,
            outcome=outcome,
            steps_triggered=tuple(steps),
            error_reason="",
        )
    except Exception as exc:  # noqa: BLE001 -- Step 5 fail-open isolation
        return _do_fallback(f"unexpected pre-emit error ({type(exc).__name__}): {exc}")


__all__ = [
    "BIDI_INVISIBLE_CODEPOINTS",
    "DEFAULT_MAX_BYTES",
    "HARNESS_BYTE_CAPS",
    "PreEmitOutcome",
    "PreEmitResult",
    "TRUNCATION_MARKER",
    "UNSAFE_CONTROL_CODEPOINTS",
    "enforce_byte_cap",
    "fail_open_fallback",
    "sanitize_utf8",
    "strip_unsafe_chars",
    "truncate_utf8_bytes",
    "validate_and_sanitize",
]
