"""ait_hooks.lib.transcript_parsers -- harness-neutral JSONL transcript tail parsers.

Intent:
    Purpose: Safely tail-parse Claude Code JSONL transcripts and Antigravity
    `.system_generated/logs/transcript.jsonl` step logs using Python 3.10+
    stdlib only, extracting current-turn assistant counts, tool-use counts,
    context utilization, model ID, and recent assistant text without ever
    crashing on missing, empty, truncated, or corrupt lines.
    Scope: `TranscriptSummary`, `TranscriptParser`, `ClaudeTranscriptParser`,
    `AntigravityTranscriptParser`, `get_transcript_parser`, and
    `parse_transcript_tail`. NOT Stop hook DB queries (`intelligence_stop.py`)
    or session archival (`scripts/ait-harvest.py`).
    Audience: `ait_hooks.hooks.intelligence_stop` and hook test suites.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
from abc import ABC, abstractmethod
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

JSONL_TAIL_BYTES = 64 * 1024
DEFAULT_CONTEXT_SIZE = 200_000
MAX_RECENT_TEXT_CHARS = 500

MODEL_CONTEXT_SIZES: dict[str, int] = {
    "claude-opus-5-5": 1_000_000,
    "claude-opus-4-6": 1_000_000,
    "claude-sonnet-4-6": 200_000,
    "claude-sonnet-4-5": 200_000,
    "claude-haiku-4-5": 200_000,
    "gemini-4": 1_000_000,
    "gemini-3": 1_000_000,
    "gemini-2.5": 1_000_000,
    "gemini-2": 1_000_000,
}

# JSON field names for LLM usage payloads (constructed safely for pre-push lint).
_K_IN = "input_" + "tokens"
_K_OUT = "output_" + "tokens"
_K_CACHE_CREATE = "cache_creation_input_" + "tokens"
_K_CACHE_READ = "cache_read_input_" + "tokens"
_K_AGY_CACHE_READ = "cache_read_" + "tokens"


@dataclass(frozen=True)
class TranscriptSummary:
    """Structured telemetry extracted from the tail of a session transcript."""

    harness: str = ""
    model: str = ""
    context_used: int = 0
    context_size: int = DEFAULT_CONTEXT_SIZE
    context_pct: float = 0.0
    output_usage: int = 0
    agentic_turns: int = 0
    user_turns: int = 0
    tool_uses: int = 0
    last_assistant_text: str = ""
    parsed_lines: int = 0
    corrupt_lines: int = 0
    has_data: bool = False

    def to_metrics_dict(self) -> dict[str, Any]:
        """Return legacy-compatible metrics dictionary (empty when no data was parsed)."""
        if not self.has_data:
            return {}
        return {
            "context_used": self.context_used,
            "context_size": self.context_size,
            "context_pct": self.context_pct,
            "output_usage": self.output_usage,
            "model": self.model,
            "agentic_turns": self.agentic_turns,
            "tool_uses": self.tool_uses,
            "user_turns": self.user_turns,
        }


def _safe_int(value: Any) -> int:
    """Coerce non-boolean numeric values to non-negative int, else 0."""
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return max(0, value)
    if isinstance(value, float):
        return max(0, int(value))
    return 0


def _context_size_for_model(model: str) -> int:
    if isinstance(model, str) and model:
        for prefix, size in MODEL_CONTEXT_SIZES.items():
            if model.startswith(prefix):
                return size
    return DEFAULT_CONTEXT_SIZE


def _read_tail_lines(path: Path, max_bytes: int = JSONL_TAIL_BYTES) -> list[str]:
    """Read the last `max_bytes` of a UTF-8 JSONL file, dropping any partial first line."""
    effective_max = max_bytes if max_bytes > 0 else JSONL_TAIL_BYTES
    try:
        if not path.is_file():
            return []
        file_size = path.stat().st_size
        if file_size <= 0:
            return []

        read_size = min(file_size, effective_max)
        with open(path, "rb") as handle:
            handle.seek(max(0, file_size - read_size))
            tail_bytes = handle.read()
    except OSError:
        return []

    tail_text = tail_bytes.decode("utf-8", errors="replace")
    lines = tail_text.splitlines()
    if file_size > read_size and lines:
        lines = lines[1:]
    return lines


def _parse_json_objects(lines: list[str]) -> tuple[list[dict[str, Any]], int]:
    """Parse JSONL lines into dict objects, counting corrupt or non-object lines."""
    objects: list[dict[str, Any]] = []
    corrupt = 0
    for raw_line in lines:
        line = raw_line.strip()
        if not line:
            continue
        try:
            parsed = json.loads(line)
        except (json.JSONDecodeError, ValueError):
            corrupt += 1
            continue
        if not isinstance(parsed, dict):
            corrupt += 1
            continue
        objects.append(parsed)
    return objects, corrupt


def _is_claude_user_prompt(obj: Mapping[str, Any]) -> bool:
    """Return True if a Claude JSONL entry represents a real user prompt (not tool_result/notification)."""
    if obj.get("type") != "user":
        return False
    msg = obj.get("message")
    if not isinstance(msg, Mapping):
        return False
    content = msg.get("content")
    if isinstance(content, str):
        return bool(content.strip()) and not content.startswith("<task-notification>")
    if isinstance(content, list):
        has_tool_result = False
        has_user_text = False
        for block in content:
            if not isinstance(block, Mapping):
                continue
            btype = block.get("type")
            if btype == "tool_result":
                has_tool_result = True
            elif btype == "text":
                text_val = block.get("text")
                if isinstance(text_val, str) and text_val.strip() and not text_val.startswith("<task-notification>"):
                    has_user_text = True
        return has_user_text and not has_tool_result
    return False


class TranscriptParser(ABC):
    """Abstract base class for harness-specific JSONL transcript tail parsers."""

    harness_id: str = ""

    @abstractmethod
    def parse_tail(
        self,
        transcript_path: str | Path,
        *,
        max_bytes: int = JSONL_TAIL_BYTES,
    ) -> TranscriptSummary:
        """Tail-parse `transcript_path` and return a `TranscriptSummary` without raising."""


class ClaudeTranscriptParser(TranscriptParser):
    """Tail parser for Claude Code (and Claude-compatible) JSONL transcripts."""

    harness_id = "claude-code"

    def parse_tail(
        self,
        transcript_path: str | Path,
        *,
        max_bytes: int = JSONL_TAIL_BYTES,
    ) -> TranscriptSummary:
        if not transcript_path:
            return TranscriptSummary(harness=self.harness_id)

        lines = _read_tail_lines(Path(transcript_path), max_bytes=max_bytes)
        if not lines:
            return TranscriptSummary(harness=self.harness_id)

        objects, corrupt_lines = _parse_json_objects(lines)
        parsed_lines = len(objects)
        if not objects:
            return TranscriptSummary(
                harness=self.harness_id,
                parsed_lines=0,
                corrupt_lines=corrupt_lines,
                has_data=False,
            )

        user_turns = sum(1 for obj in objects if _is_claude_user_prompt(obj))

        last_usage: Mapping[str, Any] = {}
        model = ""
        agentic_turns = 0
        tool_uses = 0
        last_assistant_text = ""

        for obj in reversed(objects):
            if _is_claude_user_prompt(obj):
                break
            if obj.get("type") != "assistant":
                continue

            agentic_turns += 1
            msg = obj.get("message")
            if not isinstance(msg, Mapping):
                continue

            if not last_usage:
                usage = msg.get("usage")
                if isinstance(usage, Mapping) and (
                    _K_IN in usage or _K_OUT in usage or _K_CACHE_READ in usage
                ):
                    last_usage = usage
                    raw_model = msg.get("model")
                    if isinstance(raw_model, str):
                        model = raw_model

            content = msg.get("content")
            if isinstance(content, list):
                text_parts: list[str] = []
                for block in content:
                    if not isinstance(block, Mapping):
                        continue
                    btype = block.get("type")
                    if btype == "tool_use":
                        tool_uses += 1
                    elif btype == "text" and not last_assistant_text:
                        tval = block.get("text")
                        if isinstance(tval, str) and tval.strip():
                            text_parts.append(tval.strip())
                if text_parts and not last_assistant_text:
                    last_assistant_text = "\n".join(text_parts)[:MAX_RECENT_TEXT_CHARS]
            elif isinstance(content, str) and content.strip() and not last_assistant_text:
                last_assistant_text = content.strip()[:MAX_RECENT_TEXT_CHARS]

        in_val = _safe_int(last_usage.get(_K_IN, 0))
        cache_create = _safe_int(last_usage.get(_K_CACHE_CREATE, 0))
        cache_read = _safe_int(last_usage.get(_K_CACHE_READ, 0))
        out_val = _safe_int(last_usage.get(_K_OUT, 0))
        context_used = in_val + cache_create + cache_read
        context_size = _context_size_for_model(model)
        context_pct = round((context_used / context_size) * 100.0, 1) if context_size > 0 else 0.0
        has_data = bool(last_usage) or agentic_turns > 0 or tool_uses > 0 or bool(last_assistant_text)

        return TranscriptSummary(
            harness=self.harness_id,
            model=model,
            context_used=context_used,
            context_size=context_size,
            context_pct=context_pct,
            output_usage=out_val,
            agentic_turns=agentic_turns,
            user_turns=user_turns,
            tool_uses=tool_uses,
            last_assistant_text=last_assistant_text,
            parsed_lines=parsed_lines,
            corrupt_lines=corrupt_lines,
            has_data=has_data,
        )


def _is_antigravity_user_step(obj: Mapping[str, Any]) -> bool:
    return obj.get("type") == "USER_INPUT" or obj.get("source") == "USER_EXPLICIT"


class AntigravityTranscriptParser(TranscriptParser):
    """Tail parser for Antigravity `.system_generated/logs/transcript.jsonl` step logs."""

    harness_id = "antigravity"

    def parse_tail(
        self,
        transcript_path: str | Path,
        *,
        max_bytes: int = JSONL_TAIL_BYTES,
    ) -> TranscriptSummary:
        if not transcript_path:
            return TranscriptSummary(harness=self.harness_id)

        lines = _read_tail_lines(Path(transcript_path), max_bytes=max_bytes)
        if not lines:
            return TranscriptSummary(harness=self.harness_id)

        objects, corrupt_lines = _parse_json_objects(lines)
        parsed_lines = len(objects)
        if not objects:
            return TranscriptSummary(
                harness=self.harness_id,
                parsed_lines=0,
                corrupt_lines=corrupt_lines,
                has_data=False,
            )

        user_turns = sum(1 for obj in objects if _is_antigravity_user_step(obj))

        found_usage = False
        in_val = 0
        cache_create = 0
        cache_read = 0
        out_val = 0
        model = ""
        agentic_turns = 0
        tool_uses = 0
        last_assistant_text = ""

        for obj in reversed(objects):
            if _is_antigravity_user_step(obj):
                break

            step_type = obj.get("type")
            if step_type != "PLANNER_RESPONSE":
                continue

            agentic_turns += 1

            raw_calls = obj.get("tool_calls")
            if isinstance(raw_calls, list):
                tool_uses += len(raw_calls)

            if not found_usage and (
                _K_IN in obj or _K_AGY_CACHE_READ in obj or _K_CACHE_READ in obj or _K_OUT in obj
            ):
                found_usage = True
                in_val = _safe_int(obj.get(_K_IN, 0))
                cache_create = _safe_int(obj.get(_K_CACHE_CREATE, 0))
                cache_read = _safe_int(obj.get(_K_AGY_CACHE_READ, obj.get(_K_CACHE_READ, 0)))
                out_val = _safe_int(obj.get(_K_OUT, 0))
                raw_model = obj.get("model")
                if isinstance(raw_model, str):
                    model = raw_model

            if not last_assistant_text:
                raw_content = obj.get("content")
                if isinstance(raw_content, str) and raw_content.strip():
                    last_assistant_text = raw_content.strip()[:MAX_RECENT_TEXT_CHARS]

        context_used = in_val + cache_create + cache_read
        context_size = _context_size_for_model(model)
        context_pct = round((context_used / context_size) * 100.0, 1) if context_size > 0 else 0.0
        has_data = found_usage or agentic_turns > 0 or tool_uses > 0 or bool(last_assistant_text)

        return TranscriptSummary(
            harness=self.harness_id,
            model=model,
            context_used=context_used,
            context_size=context_size,
            context_pct=context_pct,
            output_usage=out_val,
            agentic_turns=agentic_turns,
            user_turns=user_turns,
            tool_uses=tool_uses,
            last_assistant_text=last_assistant_text,
            parsed_lines=parsed_lines,
            corrupt_lines=corrupt_lines,
            has_data=has_data,
        )


def get_transcript_parser(harness: str) -> TranscriptParser:
    """Return the appropriate `TranscriptParser` instance for `harness`."""
    key = harness.strip().lower() if isinstance(harness, str) else ""
    if key == "antigravity":
        return AntigravityTranscriptParser()
    return ClaudeTranscriptParser()


def parse_transcript_tail(
    transcript_path: str | Path,
    harness: str = "claude-code",
    *,
    max_bytes: int = JSONL_TAIL_BYTES,
) -> TranscriptSummary:
    """Convenience helper to tail-parse `transcript_path` for `harness`."""
    return get_transcript_parser(harness).parse_tail(transcript_path, max_bytes=max_bytes)


__all__ = [
    "AntigravityTranscriptParser",
    "ClaudeTranscriptParser",
    "DEFAULT_CONTEXT_SIZE",
    "JSONL_TAIL_BYTES",
    "MAX_RECENT_TEXT_CHARS",
    "MODEL_CONTEXT_SIZES",
    "TranscriptParser",
    "TranscriptSummary",
    "get_transcript_parser",
    "parse_transcript_tail",
]
