"""ait_hooks.hooks.standing_order_guard -- universal shell standing-order guard.

Intent:
    Purpose: Enforce aitools user standing orders (USO: simple shell commands,
    scratch files for 4+ line scripts, dedicated tools for file operations)
    across every supported AI coding harness via `CanonicalEvent`, scanning
    `event.command` ONLY (fixing the raw-stdin metadata false-positive bug in
    `standing-order-guard.sh:205-208`), preserving Incident #51 (`grep`/`find`
    allowed) and Incident #82 (single-line read-only `sed -n` exemption), and
    rendering harness-native tool names via `HarnessAdapter.tool_display_name`.
    Scope: All 13 standing-order checks, exemptions, per-check/hook observe vs.
    enforce mode resolution, and structured telemetry (`src: "sog"`). NOT
    harness wire formatting (`adapters/`) or manifest dispatch (`registry.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import re
from collections.abc import Mapping
from typing import Any

from ait_hooks.adapters import get_adapter
from ait_hooks.ir import CanonicalEvent, Capability, HookVerdict, Mode
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "standing-order-guard"

DEFAULT_CHECK_MODES: dict[str, Mode] = {
    "scratch": "enforce",
    "and": "enforce",
    "or": "enforce",
    "semicolon": "enforce",
    "subshell": "enforce",
    "backtick": "enforce",
    "glob-rm": "enforce",
    "cat": "enforce",
    "head": "enforce",
    "tail": "enforce",
    "sed": "enforce",
    "awk": "enforce",
    "echo-redirect": "enforce",
}

_FALLBACK_TOOL_NAMES: dict[Capability, str] = {
    "shell": "shell",
    "file_read": "file-read",
    "file_write": "file-write",
    "file_search": "file-search",
    "subagent": "subagent",
    "workflow": "workflow",
    "mcp": "MCP",
    "other": "tool",
}

_ALLOWLIST_EXACT: frozenset[str] = frozenset(
    {
        "pwsh",
        "powershell",
        "git",
        "perl",
        "uv",
        "npm",
        "node",
        "cargo",
        "rustup",
        "brew",
        "winget",
        "choco",
    }
)
_ALLOWLIST_PREFIXES: tuple[str, ...] = ("python", "pip")

_SEMICOLON_EXEMPT_RE = re.compile(r"^[ \t]*(?:pwsh|powershell|perl)[ \t]")

# Read-only sed exemption (Incident #82): single-line `sed -n '<addr>p' <file>...`
# Address must be N, $, N,M, N,$, etc. followed by p (optionally single-quoted);
# every later argument must not start with '-' (no -i/--in-place) and may not
# contain shell redirection/chaining metacharacters (< > | ; &).
_SED_READONLY_RE = re.compile(
    r"^sed[ \t]+-n[ \t]+"
    r"(?:'(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p'|(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p)"
    r"(?:[ \t]+[^-\s<>|;&'][^\s<>|;&]*)+[ \t]*$"
)

_ECHO_REDIRECT_PREFIX_RE = re.compile(r"^(?:echo|printf)(?:[\s>]|$)")


def _tool_name(harness: str, capability: Capability) -> str:
    """Resolve harness-native display name for capability, falling back safely."""
    try:
        return get_adapter(harness).tool_display_name(capability)
    except KeyError:
        return _FALLBACK_TOOL_NAMES.get(capability, "tool")


def _resolve_check_mode(check_name: str, config: Mapping[str, Any]) -> Mode:
    """Resolve effective mode for one check, respecting hook-level observe safety."""
    hook_mode = config.get("mode")
    if hook_mode == "observe":
        return "observe"
    check_modes = config.get("check_modes")
    if isinstance(check_modes, Mapping):
        override = check_modes.get(check_name)
        if override in ("enforce", "observe"):
            return override  # type: ignore[return-value]
    return DEFAULT_CHECK_MODES.get(check_name, "enforce")


def _violation(
    message: str,
    check_name: str,
    command: str,
    config: Mapping[str, Any],
) -> HookVerdict:
    """Build an enforce or observe HookVerdict for a standing-order violation."""
    mode = _resolve_check_mode(check_name, config)
    if mode == "enforce":
        return HookVerdict(
            hook_id=HOOK_ID,
            action="deny",
            mode="enforce",
            reason=message,
            context="",
            telemetry=[{"type": "hook_block", "src": "sog", "d": {"check": check_name}}],
            log_lines=[],
            metadata={"check": check_name},
        )
    return HookVerdict(
        hook_id=HOOK_ID,
        action="deny",
        mode="observe",
        reason=message,
        context=f"[WOULD-BLOCK] {message}",
        telemetry=[{"type": "hook_warn", "src": "sog", "d": {"check": check_name, "mode": "observe"}}],
        log_lines=[f"[WOULD-BLOCK] {message} | cmd: {command}"],
        metadata={"check": check_name},
    )


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Evaluate a shell CanonicalEvent against all 13 standing-order checks."""
    del ctx  # Logging and telemetry emission are handled centrally by registry.py.
    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}
    default_mode: Mode = "observe" if cfg.get("mode") == "observe" else "enforce"

    if event.capability != "shell" and not event.command:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=default_mode)

    command = event.command
    if not command:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=default_mode)

    shell_tool = _tool_name(event.harness, "shell")
    read_tool = _tool_name(event.harness, "file_read")
    write_tool = _tool_name(event.harness, "file_write")

    # 1. USO: Scratch files for complex scripting (4+ lines / 3+ newlines)
    normalized_cmd = command.replace("\r\n", "\n").replace("\r", "\n")
    newline_count = normalized_cmd.count("\n")
    if newline_count >= 3:
        line_count = newline_count + 1
        return _violation(
            f"USO: Scratch files --: This command is ~{line_count} lines long. "
            f"Write it to a temp .sh or .ps1 file using the {write_tool} tool, "
            f"execute with {shell_tool}, then clean up. USO: never inline long "
            f"commands in the {shell_tool} tool.",
            "scratch",
            command,
            cfg,
        )

    # 2-4. USO: Simple Bash commands only — compound operators (before allowlist)
    if "&&" in command:
        return _violation(
            "USO: Simple Bash commands only --: Don't use '&&' to chain commands. "
            f"Make separate {shell_tool} tool calls instead. For git in another repo, "
            "use 'git -C /path' instead of 'cd /path && git'.",
            "and",
            command,
            cfg,
        )
    if "||" in command:
        return _violation(
            "USO: Simple Bash commands only --: Don't use '||' to chain commands. "
            f"Make separate {shell_tool} tool calls instead.",
            "or",
            command,
            cfg,
        )
    if ";" in command and not _SEMICOLON_EXEMPT_RE.match(command):
        return _violation(
            "USO: Simple Bash commands only --: Don't use ';' to chain commands. "
            f"Make separate {shell_tool} tool calls instead.",
            "semicolon",
            command,
            cfg,
        )

    # 5-6. USO: Simple Bash commands only — command substitution (event.command ONLY)
    if "$(" in command:
        return _violation(
            "USO: Simple Bash commands only --: Don't use '$(...)' command substitution. "
            f"For commit messages, write to a temp file with {write_tool} and use "
            "'git commit -F'. For other values, compute in a prior step.",
            "subshell",
            command,
            cfg,
        )
    if "`" in command:
        return _violation(
            "USO: Simple Bash commands only --: Don't use backtick command substitution. "
            f"For commit messages, write to a temp file with {write_tool} and use "
            "'git commit -F'. For other values, compute in a prior step.",
            "backtick",
            command,
            cfg,
        )

    # First-word allowlist (legitimate shell tools)
    parts = command.split(None, 1)
    first_word = parts[0] if parts else ""
    if first_word in _ALLOWLIST_EXACT or first_word.startswith(_ALLOWLIST_PREFIXES):
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=default_mode)

    # 7. USO: Simple Bash commands only — globs in destructive rm
    if first_word == "rm" and ("*" in command or "?" in command):
        return _violation(
            "USO: Simple Bash commands only --: Don't use glob patterns (*, ?) with 'rm'. "
            "Write a cleanup script listing the specific files, execute it, then clean up "
            "the script.",
            "glob-rm",
            command,
            cfg,
        )

    # 8-10. USO: Dedicated tools — standalone file-reading utilities (pipelines allowed)
    has_pipe = "|" in command
    if first_word == "cat" and not has_pipe:
        return _violation(
            f"USO: Dedicated tools --: Use the {read_tool} tool instead of 'cat' to read "
            f"files. The {read_tool} tool provides line numbers and handles large files better.",
            "cat",
            command,
            cfg,
        )
    if first_word == "head" and not has_pipe:
        return _violation(
            f"USO: Dedicated tools --: Use the {read_tool} tool with offset/limit parameters "
            f"instead of 'head'. Example: {read_tool} with limit=20 for the first 20 lines.",
            "head",
            command,
            cfg,
        )
    if first_word == "tail" and not has_pipe:
        return _violation(
            f"USO: Dedicated tools --: Use the {read_tool} tool with offset parameter instead "
            f"of 'tail'. Example: {read_tool} with offset=100 to start from line 100.",
            "tail",
            command,
            cfg,
        )

    # Note: grep, find, glob, and ls are explicitly allowed (Incident #51 — Antigravity
    # and Claude Code environments without native Grep/Glob rely on shell search).

    # 11. USO: Dedicated tools — sed (pipelines and single-line #82 sed -n allowed)
    if first_word == "sed" and not has_pipe:
        if not (newline_count == 0 and _SED_READONLY_RE.match(command)):
            return _violation(
                f"USO: Dedicated tools --: Use the {write_tool} tool instead of 'sed' to "
                "modify files. For non-trivial string manipulation, use Perl (USO: Perl for "
                "string manipulation). Read-only line prints (sed -n 'N,Mp' file) are allowed; "
                f"the {read_tool} tool with offset/limit is preferred.",
                "sed",
                command,
                cfg,
            )

    # 12. USO: Dedicated tools — awk (pipelines allowed)
    if first_word == "awk" and not has_pipe:
        return _violation(
            f"USO: Dedicated tools --: Use the {read_tool} tool instead of 'awk' to process "
            "files. For string manipulation, use Perl (USO: Perl for string manipulation).",
            "awk",
            command,
            cfg,
        )

    # 13. USO: Dedicated tools — echo/printf redirection on first line
    first_line = normalized_cmd.split("\n", 1)[0].lstrip()
    if _ECHO_REDIRECT_PREFIX_RE.match(first_line) and ">" in first_line:
        return _violation(
            f"USO: Dedicated tools --: Use the {write_tool} tool instead of echo/printf "
            f"redirection to create files. The {write_tool} tool handles encoding and "
            "permissions correctly.",
            "echo-redirect",
            command,
            cfg,
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode=default_mode,
        telemetry=[{"type": "hook_fire", "src": "sog", "d": {"result": "allow"}}],
    )


__all__ = ["DEFAULT_CHECK_MODES", "HOOK_ID", "evaluate"]
