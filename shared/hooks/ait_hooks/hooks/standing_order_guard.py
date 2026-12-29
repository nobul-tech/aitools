"""ait_hooks.hooks.standing_order_guard -- capability-aware shell standing-order guard.

Intent:
    Purpose: Enforce aitools user standing orders (USO: simple shell commands,
    scratch files for 4+ line scripts, Managed CLI Tools package-runner ban, and
    dedicated tools for file operations) across every supported AI coding harness
    via `CanonicalEvent`, scanning `event.command` ONLY, cleanly separating
    Universal Shell Discipline & Package Runner checks (all harnesses, including
    Codex) from Dedicated File-Op Tool checks (gated dynamically on harness
    read/write capabilities so harnesses lacking dedicated file tools such as
    Codex are not forced into false violations), using a general POSIX
    quote-aware shell scanner with an explicit subshell-wrapper denylist,
    preserving Incident #51 (`grep`/`find` allowed), Incident #82 (single-line
    read-only `sed -n` exemption), and the PowerShell `;`-only exemption
    (`cross-platform.md`, `hook-rollout.md`), and emitting 4-part actionable
    diagnostics (`rule/owner`, `defect`, `repair`, `retest`).
    Scope: All 14 standing-order checks (8 universal + 6 capability-gated
    dedicated file-op checks), POSIX quote-aware scanner, subshell-wrapper
    denylist, capability gating, per-check/hook observe vs. enforce mode
    resolution, and structured telemetry (`src: "sog"`). NOT harness wire
    formatting (`adapters/`) or manifest dispatch (`registry.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Architecture:
    1. Universal Shell Discipline & Package Runner checks (`UNIVERSAL_CHECKS`)
       apply on EVERY harness (including Codex): `scratch`, `and`, `or`,
       `semicolon`, `subshell`, `backtick`, `package-runner`, `glob-rm`.
    2. Dedicated File-Op Tool checks (`DEDICATED_FILE_OP_CHECKS`) apply ONLY on
       harnesses that possess dedicated file-read and file-write tools
       (`claude-code`, `cursor`, `antigravity`, `grok-tui`, `gemini-cli`,
       `opencode`) and automatically skip on harnesses that lack them (such as
       `codex`, where `capabilities.file_read` is empty and shell reading is
       mandatory): `cat`, `head`, `tail`, `sed`, `awk`, `echo-redirect`.
       Configurable via `config.file_op_checks` (`"auto"` | `bool` |
       per-harness map) and `config.file_op_require_capabilities`.

Static Shell-Parser Boundaries & Residual Risks (`viewsesh#458`):
    This hook performs fast, zero-subprocess static lexical inspection and
    deliberately does NOT execute or simulate a full shell runtime. Known
    residual boundaries that static scanning cannot inspect:
    1. Heredoc / stdin feeds (`sh <<'EOF'`, `base64 -d | sh`, `printf '...' | bash`):
       4+ line inline heredocs are caught by `scratch`, but single-line stdin
       pipes into a shell cannot be decoded without running the producer.
    2. Variable and dynamic indirection (`cmd=npx; $cmd foo`, `op="&&"; eval "$a $op $b"`):
       runtime variable expansion is not evaluated (literal `eval '...'` strings
       are inspected statically).
    3. Script-interpreter indirection (`python3 -c 'os.system(...)'`,
       `node -e 'execSync(...)'`, `perl -e 'system(...)'`): intentionally not
       parsed as shell code so embedded quotes/operators do not false-positive.
    4. Encoded shell payloads (`pwsh -EncodedCommand <base64>`): opaque base64
       payloads are not decoded statically.
    5. Non-POSIX dialect syntax: shell-specific operators outside POSIX quoting
       (e.g., `cmd.exe` single `&` chaining and `^` escapes; PowerShell backtick
       escape sequences inside double quotes) are approximated rather than
       fully emulated.
    6. POSIX parameter-expansion word-splitting (`${UNSET:-a && b}`): unquoted
       contents inside `${...}` fail safe toward operator detection without
       simulating runtime variable values.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import re
from collections.abc import Iterator, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from ait_hooks.adapters import get_adapter
from ait_hooks.ir import CanonicalEvent, Capability, HookVerdict, Mode
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "standing-order-guard"

UNIVERSAL_CHECKS: tuple[str, ...] = (
    "scratch",
    "and",
    "or",
    "semicolon",
    "subshell",
    "backtick",
    "package-runner",
    "glob-rm",
)

DEDICATED_FILE_OP_CHECKS: tuple[str, ...] = (
    "cat",
    "head",
    "tail",
    "sed",
    "awk",
    "echo-redirect",
)

DEFAULT_CHECK_MODES: dict[str, Mode] = {
    "scratch": "enforce",
    "and": "enforce",
    "or": "enforce",
    "semicolon": "enforce",
    "subshell": "enforce",
    "backtick": "enforce",
    # Widening check (Managed CLI Tools): starts in observe per hook-rollout.md
    "package-runner": "observe",
    "glob-rm": "enforce",
    "cat": "enforce",
    "head": "enforce",
    "tail": "enforce",
    "sed": "enforce",
    "awk": "enforce",
    "echo-redirect": "enforce",
}

_DEFAULT_FILE_OP_REQUIRED_CAPABILITIES: tuple[str, ...] = ("file_read", "file_write")

# Fallback harness file-op capabilities used only when a harness is absent from
# `hooks-manifest.json`'s `capabilities` section (e.g., future `opencode` or
# minimal synthetic test manifests). Manifest entries always win when present.
_DEFAULT_HARNESS_FILE_CAPABILITIES: dict[str, dict[str, bool]] = {
    "claude-code": {"file_read": True, "file_write": True},
    "antigravity": {"file_read": True, "file_write": True},
    "cursor": {"file_read": True, "file_write": True},
    "grok-tui": {"file_read": True, "file_write": True},
    "gemini-cli": {"file_read": True, "file_write": True},
    "opencode": {"file_read": True, "file_write": True},
    # Codex has no dedicated Read/Write tools (shell + apply_patch only).
    "codex": {"file_read": False, "file_write": False},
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

_POSIX_SHELL_WRAPPERS: frozenset[str] = frozenset(
    {"sh", "bash", "zsh", "dash", "ksh", "fish", "ash"}
)
_PWSH_WRAPPERS: frozenset[str] = frozenset({"pwsh", "powershell"})
_CMD_WRAPPERS: frozenset[str] = frozenset({"cmd"})
_META_SHELL_WRAPPERS: frozenset[str] = frozenset({"eval", "exec"})

SUBSHELL_WRAPPERS: frozenset[str] = frozenset(
    _POSIX_SHELL_WRAPPERS
    | _PWSH_WRAPPERS
    | _CMD_WRAPPERS
    | _META_SHELL_WRAPPERS
    | {"cmd.exe", "powershell.exe"}
)

_MAX_WRAPPER_DEPTH = 4

# Read-only sed exemption (Incident #82): single-line `sed -n '<addr>p' <file>...`
# Address must be N, $, N,M, N,$, etc. followed by p (optionally single-quoted);
# every later argument must not start with '-' (no -i/--in-place) and may not
# contain shell redirection/chaining metacharacters (< > | ; &).
_SED_READONLY_RE = re.compile(
    r"^sed[ \t]+-n[ \t]+"
    r"(?:'(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p'|(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p)"
    r"(?:[ \t]+[^-\s<>|;&'][^\s<>|;&]*)+[ \t]*$"
)

_ENV_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
_PATH_SPLIT_RE = re.compile(r"[/\\]")
_WIN_EXE_SUFFIXES: tuple[str, ...] = (".exe", ".cmd", ".bat", ".ps1")

_ENV_ARG_FLAGS: frozenset[str] = frozenset({"-u", "--unset", "-C", "--chdir", "-P", "-S", "--split-string"})
_NICE_ARG_FLAGS: frozenset[str] = frozenset({"-n", "--adjustment"})
_SUDO_ARG_FLAGS: frozenset[str] = frozenset(
    {"-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-T", "-U", "-c"}
)
_TIMEOUT_ARG_FLAGS: frozenset[str] = frozenset({"-k", "-s", "--kill-after", "--signal"})
_XARGS_ARG_FLAGS: frozenset[str] = frozenset(
    {
        "-I",
        "-L",
        "-n",
        "-P",
        "-s",
        "-E",
        "-d",
        "-a",
        "-J",
        "-R",
        "-S",
        "--max-args",
        "--max-procs",
        "--replace",
        "--delimiter",
        "--arg-file",
        "--eof",
    }
)
_NPM_ARG_FLAGS: frozenset[str] = frozenset(
    {
        "-C",
        "--prefix",
        "-w",
        "--workspace",
        "--loglevel",
        "--registry",
        "--cache",
        "--userconfig",
        "--globalconfig",
        "--tag",
        "--otp",
        "--color",
        "--script-shell",
        "--shell",
        "--node-options",
        "-p",
        "--package",
    }
)
_PWSH_VALUE_FLAGS: frozenset[str] = frozenset(
    {
        "-executionpolicy",
        "-ep",
        "-workingdirectory",
        "-wd",
        "-windowstyle",
        "-w",
        "-inputformat",
        "-if",
        "-outputformat",
        "-of",
        "-configurationname",
        "-settingsfile",
    }
)
_PWSH_FILE_FLAGS: frozenset[str] = frozenset({"-file", "-f"})
_PWSH_COMMAND_FLAGS: frozenset[str] = frozenset({"-c", "-cmd", "-command", "/c", "/command"})
_PWSH_ENCODED_FLAGS: frozenset[str] = frozenset({"-encodedcommand", "-enc", "-ec", "-e"})
_FIND_EXEC_FLAGS: frozenset[str] = frozenset({"-exec", "-execdir", "-ok", "-okdir"})

# Cache for manifest `capabilities` reads keyed by (manifest_path, mtime_ns, size).
_MANIFEST_CAPS_CACHE: dict[tuple[str, int, int], dict[str, Any]] = {}


@dataclass(frozen=True)
class _ShellWord:
    """Single lexed shell token with quote provenance."""

    text: str
    was_quoted: bool


@dataclass(frozen=True)
class _ScanResult:
    """Result of quote-aware POSIX (or cmd.exe) shell lexical scanning."""

    has_and: bool
    has_or: bool
    has_semicolon: bool
    has_subshell: bool
    has_backtick: bool
    has_unquoted_pipe: bool
    has_unquoted_gt_first_line: bool
    segments: tuple[tuple[_ShellWord, ...], ...]


def _tool_name(harness: str, capability: Capability) -> str:
    """Resolve harness-native display name for capability, falling back safely."""
    try:
        return get_adapter(harness).tool_display_name(capability)
    except KeyError:
        return _FALLBACK_TOOL_NAMES.get(capability, "tool")


def _format_diagnostic(rule_owner: str, defect: str, repair: str, retest: str) -> str:
    """Format a 4-part actionable diagnostic (`rule/owner`, `defect`, `repair`, `retest`)."""
    return f"{rule_owner} --: {defect} Repair: {repair} Retest: {retest}"


def _normalize_cmd_name(token_text: str) -> str:
    """Extract lowercase command basename across POSIX/Windows paths and suffixes."""
    if not token_text:
        return ""
    base = _PATH_SPLIT_RE.split(token_text)[-1].lower()
    for suffix in _WIN_EXE_SUFFIXES:
        if base.endswith(suffix) and len(base) > len(suffix):
            base = base[: -len(suffix)]
            break
    return base


def _load_manifest_capabilities(ctx: RuntimeContext | None) -> Mapping[str, Any]:
    """Load `capabilities` mapping from `<ctx.hooks_root>/hooks-manifest.json` with stat caching."""
    if ctx is None:
        return {}
    manifest_path = Path(ctx.hooks_root) / "hooks-manifest.json"
    try:
        st = manifest_path.stat()
    except OSError:
        return {}

    cache_key = (str(manifest_path), st.st_mtime_ns, st.st_size)
    cached = _MANIFEST_CAPS_CACHE.get(cache_key)
    if cached is not None:
        return cached

    try:
        parsed = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}

    raw_caps = parsed.get("capabilities") if isinstance(parsed, Mapping) else None
    caps: dict[str, Any] = dict(raw_caps) if isinstance(raw_caps, Mapping) else {}
    if len(_MANIFEST_CAPS_CACHE) > 32:
        _MANIFEST_CAPS_CACHE.clear()
    _MANIFEST_CAPS_CACHE[cache_key] = caps
    return caps


def _parse_bool_toggle(value: Any) -> bool | None:
    """Parse an explicit boolean/string toggle; return None for 'auto' or unrecognized values."""
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        low = value.strip().lower()
        if low in ("true", "enabled", "on", "yes"):
            return True
        if low in ("false", "disabled", "off", "no"):
            return False
    return None


def _should_run_file_op_checks(
    harness: str,
    ctx: RuntimeContext | None,
    config: Mapping[str, Any],
) -> bool:
    """Return True iff Dedicated File-Op Tool checks apply to `harness`.

    Precedence:
    1. Explicit `config["file_op_checks"]` (bool, string toggle, or per-harness map).
    2. Dynamic capability check over `config["file_op_require_capabilities"]`
       (default `("file_read", "file_write")`), reading capabilities from
       `config["harness_capabilities"]` if provided, else `hooks-manifest.json`,
       else `_DEFAULT_HARNESS_FILE_CAPABILITIES` (unknown harnesses default True).
    """
    explicit = config.get("file_op_checks")
    if isinstance(explicit, Mapping):
        if harness in explicit:
            parsed = _parse_bool_toggle(explicit[harness])
            if parsed is not None:
                return parsed
        elif "default" in explicit:
            parsed = _parse_bool_toggle(explicit["default"])
            if parsed is not None:
                return parsed
    elif explicit is not None:
        parsed = _parse_bool_toggle(explicit)
        if parsed is not None:
            return parsed

    raw_req = config.get("file_op_require_capabilities")
    if isinstance(raw_req, (list, tuple)) and all(isinstance(c, str) and c for c in raw_req):
        required_caps: tuple[str, ...] = tuple(raw_req)
    else:
        required_caps = _DEFAULT_FILE_OP_REQUIRED_CAPABILITIES

    injected_caps = config.get("harness_capabilities")
    caps_map: Mapping[str, Any] = (
        injected_caps if isinstance(injected_caps, Mapping) else _load_manifest_capabilities(ctx)
    )

    for cap in required_caps:
        cap_entry = caps_map.get(cap)
        if isinstance(cap_entry, Mapping) and harness in cap_entry:
            matcher = cap_entry.get(harness)
            has_cap = isinstance(matcher, str) and bool(matcher.strip())
        elif harness in _DEFAULT_HARNESS_FILE_CAPABILITIES:
            has_cap = _DEFAULT_HARNESS_FILE_CAPABILITIES[harness].get(cap, True)
        else:
            has_cap = True
        if not has_cap:
            return False

    return True


def _scan_shell_command(command: str, *, is_cmd: bool = False) -> _ScanResult:
    """Scan a shell command with POSIX quote semantics (or cmd.exe mode).

    - Single quotes `'...'` (POSIX): every character is literal until the next `'`
      (`\\` is NOT an escape inside `'...'`).
    - ANSI-C single quotes `$'...'` (POSIX): `\\'` and `\\\\` escape inside,
      all shell operators remain literal.
    - Double quotes `"..."`: `;`, `&&`, `||`, `|`, `>` are literal; unescaped
      `` ` `` and `$(` still execute in POSIX shells and ARE flagged, whereas
      backslash-escaped `` \\` `` and `\\$(` are literal.
    - Unclosed quotes fail safe: the unclosed tail is scanned as unquoted text.
    - In `cmd.exe` mode (`is_cmd=True`), single quotes do not quote operators.
    """
    cmd = command.replace("\r\n", "\n").replace("\r", "\n")
    n = len(cmd)
    i = 0
    line_idx = 0

    has_and = False
    has_or = False
    has_semicolon = False
    has_subshell = False
    has_backtick = False
    has_unquoted_pipe = False
    has_unquoted_gt_first_line = False

    segments: list[list[_ShellWord]] = [[]]
    cur_chars: list[str] = []
    cur_quoted = False
    in_word = False

    def flush_word() -> None:
        nonlocal cur_chars, cur_quoted, in_word
        if in_word:
            segments[-1].append(_ShellWord("".join(cur_chars), cur_quoted))
            cur_chars = []
            cur_quoted = False
            in_word = False

    def new_segment() -> None:
        flush_word()
        if segments[-1]:
            segments.append([])

    while i < n:
        ch = cmd[i]

        if ch == "\n":
            flush_word()
            line_idx += 1
            i += 1
            continue

        if ch in (" ", "\t"):
            flush_word()
            i += 1
            continue

        # Backslash escape outside quotes (POSIX)
        if not is_cmd and ch == "\\":
            if i + 1 < n:
                nxt = cmd[i + 1]
                if nxt == "\n":
                    line_idx += 1
                    i += 2
                    continue
                cur_chars.append(nxt)
                in_word = True
                i += 2
                continue
            cur_chars.append("\\")
            in_word = True
            i += 1
            continue

        # ANSI-C single quotes: $'...'
        if not is_cmd and ch == "$" and i + 1 < n and cmd[i + 1] == "'":
            j = i + 2
            ansi_chars: list[str] = []
            ansi_newlines = 0
            closed = False
            while j < n:
                c = cmd[j]
                if c == "\\" and j + 1 < n:
                    nxt = cmd[j + 1]
                    if nxt == "\n":
                        ansi_newlines += 1
                    ansi_chars.append(nxt)
                    j += 2
                    continue
                if c == "'":
                    closed = True
                    break
                if c == "\n":
                    ansi_newlines += 1
                ansi_chars.append(c)
                j += 1
            if closed:
                line_idx += ansi_newlines
                cur_chars.append("".join(ansi_chars))
                cur_quoted = True
                in_word = True
                i = j + 1
                continue
            # Unclosed ANSI-C quote -> fail safe: scan tail unquoted
            cur_chars.append("$'")
            in_word = True
            i += 2
            continue

        # POSIX single quotes: '...' (backslash is NOT an escape)
        if not is_cmd and ch == "'":
            end = cmd.find("'", i + 1)
            if end != -1:
                content = cmd[i + 1 : end]
                line_idx += content.count("\n")
                cur_chars.append(content)
                cur_quoted = True
                in_word = True
                i = end + 1
                continue
            # Unclosed single quote -> fail safe: scan tail unquoted
            i += 1
            continue

        # Double quotes: "..." (and POSIX locale $"...")
        if ch == '"' or (not is_cmd and ch == "$" and i + 1 < n and cmd[i + 1] == '"'):
            q_start = i + 1 if ch == "$" else i
            j = q_start + 1
            dq_chars: list[str] = []
            dq_newlines = 0
            dq_subshell = False
            dq_backtick = False
            closed = False
            while j < n:
                c = cmd[j]
                if not is_cmd and c == "\\" and j + 1 < n:
                    nxt = cmd[j + 1]
                    if nxt in ("\\", '"', "$", "`", "\n"):
                        if nxt == "\n":
                            dq_newlines += 1
                        else:
                            dq_chars.append(nxt)
                        j += 2
                        continue
                    dq_chars.append("\\")
                    j += 1
                    continue
                if c == '"':
                    closed = True
                    break
                if c == "\n":
                    dq_newlines += 1
                if not is_cmd:
                    if c == "`":
                        dq_backtick = True
                    elif c == "$" and j + 1 < n and cmd[j + 1] == "(":
                        dq_subshell = True
                dq_chars.append(c)
                j += 1
            if closed:
                has_subshell = has_subshell or dq_subshell
                has_backtick = has_backtick or dq_backtick
                line_idx += dq_newlines
                cur_chars.append("".join(dq_chars))
                cur_quoted = True
                in_word = True
                i = j + 1
                continue
            # Unclosed double quote -> fail safe: scan tail unquoted
            i = q_start + 1
            continue

        # Unquoted operators
        if ch == "&" and i + 1 < n and cmd[i + 1] == "&":
            has_and = True
            new_segment()
            i += 2
            continue

        if ch == "|" and i + 1 < n and cmd[i + 1] == "|":
            has_or = True
            new_segment()
            i += 2
            continue

        if ch == ";":
            has_semicolon = True
            new_segment()
            i += 1
            continue

        if ch == "$" and i + 1 < n and cmd[i + 1] == "(":
            has_subshell = True
            cur_chars.append("$(")
            in_word = True
            i += 2
            continue

        if ch == "`":
            has_backtick = True
            cur_chars.append("`")
            in_word = True
            i += 1
            continue

        if ch == "|":
            has_unquoted_pipe = True
            new_segment()
            i += 2 if (i + 1 < n and cmd[i + 1] == "&") else 1
            continue

        if ch == ">":
            if line_idx == 0:
                has_unquoted_gt_first_line = True
            flush_word()
            i += 1
            continue

        cur_chars.append(ch)
        in_word = True
        i += 1

    flush_word()
    non_empty = tuple(tuple(seg) for seg in segments if seg)
    return _ScanResult(
        has_and=has_and,
        has_or=has_or,
        has_semicolon=has_semicolon,
        has_subshell=has_subshell,
        has_backtick=has_backtick,
        has_unquoted_pipe=has_unquoted_pipe,
        has_unquoted_gt_first_line=has_unquoted_gt_first_line,
        segments=non_empty,
    )


def _unwrap_command_tokens(tokens: Sequence[_ShellWord]) -> tuple[str, list[_ShellWord]]:
    """Strip leading env assignments and transparent command wrappers, returning (cmd, args)."""
    idx = 0
    total = len(tokens)

    while idx < total:
        tok = tokens[idx]
        if not tok.was_quoted and _ENV_ASSIGN_RE.match(tok.text):
            idx += 1
            continue

        cmd = _normalize_cmd_name(tok.text)

        if cmd == "env":
            idx += 1
            while idx < total:
                arg = tokens[idx]
                if arg.text == "--":
                    idx += 1
                    break
                if arg.text in _ENV_ARG_FLAGS:
                    idx += 2
                    continue
                if arg.text.startswith("-") or (not arg.was_quoted and _ENV_ASSIGN_RE.match(arg.text)):
                    idx += 1
                    continue
                break
            continue

        if cmd == "command":
            # Critical negative control: `command -v npx` / `command -V bunx` is a lookup, not exec.
            look = idx + 1
            is_lookup = False
            while look < total:
                arg = tokens[look].text
                if arg == "--":
                    look += 1
                    break
                if arg.startswith("-") and len(arg) >= 2:
                    if "v" in arg[1:] or "V" in arg[1:]:
                        is_lookup = True
                        break
                    look += 1
                    continue
                break
            if is_lookup:
                return cmd, list(tokens[idx + 1 :])
            idx = look
            continue

        if cmd in ("time", "nohup"):
            idx += 1
            while idx < total and tokens[idx].text.startswith("-"):
                if tokens[idx].text == "--":
                    idx += 1
                    break
                idx += 1
            continue

        if cmd == "nice":
            idx += 1
            while idx < total and (tokens[idx].text.startswith("-") or tokens[idx].text.startswith("+")):
                if tokens[idx].text == "--":
                    idx += 1
                    break
                if tokens[idx].text in _NICE_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            continue

        if cmd == "sudo":
            idx += 1
            while idx < total and tokens[idx].text.startswith("-"):
                if tokens[idx].text == "--":
                    idx += 1
                    break
                if tokens[idx].text in _SUDO_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            continue

        if cmd == "exec":
            idx += 1
            while idx < total and tokens[idx].text.startswith("-"):
                if tokens[idx].text == "--":
                    idx += 1
                    break
                if tokens[idx].text == "-a":
                    idx += 2
                    continue
                idx += 1
            continue

        if cmd == "timeout":
            idx += 1
            while idx < total and tokens[idx].text.startswith("-"):
                if tokens[idx].text == "--":
                    idx += 1
                    break
                if tokens[idx].text in _TIMEOUT_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            # Skip mandatory duration positional argument
            if idx < total:
                idx += 1
            continue

        if cmd == "xargs":
            idx += 1
            while idx < total and tokens[idx].text.startswith("-"):
                if tokens[idx].text == "--":
                    idx += 1
                    break
                if tokens[idx].text in _XARGS_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            continue

        return cmd, list(tokens[idx + 1 :])

    return "", []


def _iter_executable_commands(tokens: Sequence[_ShellWord]) -> Iterator[tuple[str, list[_ShellWord]]]:
    """Yield `(cmd, args)` for a segment's main command plus any `find -exec` subcommands."""
    cmd, args = _unwrap_command_tokens(tokens)
    if not cmd:
        return
    yield cmd, args

    if cmd == "find":
        i = 0
        total = len(args)
        while i < total:
            if args[i].text in _FIND_EXEC_FLAGS:
                i += 1
                sub_tokens: list[_ShellWord] = []
                while i < total and args[i].text not in (";", "+"):
                    sub_tokens.append(args[i])
                    i += 1
                if sub_tokens:
                    sub_cmd, sub_args = _unwrap_command_tokens(sub_tokens)
                    if sub_cmd:
                        yield sub_cmd, sub_args
            i += 1


def _extract_subshell_payload(
    cmd: str,
    args: Sequence[_ShellWord],
) -> tuple[str, str, bool, bool] | None:
    """Return `(wrapper_label, script_text, allow_semicolon, is_cmd)` if `cmd` runs an inline script."""
    if cmd in _POSIX_SHELL_WRAPPERS:
        i = 0
        total = len(args)
        while i < total:
            tok = args[i].text
            if tok == "--":
                break
            if tok in ("-o", "+o"):
                i += 2
                continue
            if tok == "--command":
                if i + 1 < total:
                    return (f"{cmd} --command", args[i + 1].text, False, False)
                return None
            if tok.startswith("--command="):
                return (f"{cmd} --command", tok.split("=", 1)[1], False, False)
            if tok.startswith("-") and not tok.startswith("--") and len(tok) >= 2:
                if "c" in tok[1:]:
                    if i + 1 < total:
                        return (f"{cmd} {tok}", args[i + 1].text, False, False)
                    return None
                i += 1
                continue
            break
        return None

    if cmd in _PWSH_WRAPPERS:
        i = 0
        total = len(args)
        while i < total:
            low = args[i].text.lower()
            if low in _PWSH_FILE_FLAGS or low in _PWSH_ENCODED_FLAGS:
                return None
            if low in _PWSH_VALUE_FLAGS:
                i += 2
                continue
            if low in _PWSH_COMMAND_FLAGS:
                if i + 1 < total:
                    payload = " ".join(tok.text for tok in args[i + 1 :])
                    return (f"{cmd} {args[i].text}", payload, True, False)
                return None
            if low.startswith("-") or low.startswith("/"):
                i += 1
                continue
            break
        return None

    if cmd in _CMD_WRAPPERS:
        i = 0
        total = len(args)
        while i < total:
            low = args[i].text.lower()
            if low in ("/c", "/k", "-c"):
                if i + 1 < total:
                    payload = " ".join(tok.text for tok in args[i + 1 :])
                    return (f"{cmd} {args[i].text}", payload, False, True)
                return None
            if low.startswith("/") or low.startswith("-"):
                i += 1
                continue
            break
        return None

    if cmd == "eval":
        start = 1 if args and args[0].text == "--" else 0
        if start < len(args):
            payload = " ".join(tok.text for tok in args[start:])
            return ("eval", payload, False, False)
        return None

    return None


def _detect_package_runner(cmd: str, args: Sequence[_ShellWord]) -> str | None:
    """Return the offending package-runner label if `cmd`/`args` invokes npx, bunx, npm exec, or npm x."""
    if cmd in ("npx", "bunx"):
        return cmd

    if cmd == "npm":
        i = 0
        total = len(args)
        while i < total:
            tok = args[i].text
            if tok == "--":
                return None
            if tok in _NPM_ARG_FLAGS:
                i += 2
                continue
            if tok.startswith("-"):
                i += 1
                continue
            subcmd = tok.lower()
            if subcmd in ("exec", "x"):
                return f"npm {subcmd}"
            return None
    return None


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


def _evaluate_command_body(
    command: str,
    *,
    original_command: str,
    shell_tool: str,
    read_tool: str,
    write_tool: str,
    file_ops_enabled: bool,
    cfg: Mapping[str, Any],
    allow_semicolon: bool = False,
    is_cmd: bool = False,
    wrapper_label: str = "",
    depth: int = 0,
) -> tuple[HookVerdict | None, bool]:
    """Evaluate one shell command string, returning `(verdict, is_allowlisted)`."""
    normalized_cmd = command.replace("\r\n", "\n").replace("\r", "\n")
    newline_count = normalized_cmd.count("\n")
    in_wrapper_suffix = f" (inside '{wrapper_label}')" if wrapper_label else ""

    # 1. Universal: USO Scratch files for complex scripting (4+ lines / 3+ newlines)
    if newline_count >= 3:
        line_count = newline_count + 1
        return (
            _violation(
                _format_diagnostic(
                    "USO: Scratch files",
                    f"This command is ~{line_count} lines long{in_wrapper_suffix} (never inline long commands in {shell_tool}).",
                    f"write it to a temp .sh or .ps1 file in your session scratch directory using {write_tool} and execute it with {shell_tool}.",
                    f"re-run by executing the scratch script via a single {shell_tool} call.",
                ),
                "scratch",
                original_command,
                cfg,
            ),
            False,
        )

    # 2-6. Universal: Quote-aware compound operators & command substitution
    scan = _scan_shell_command(normalized_cmd, is_cmd=is_cmd)

    if scan.has_and:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Simple Bash commands only",
                    f"Don't use '&&' to chain commands{in_wrapper_suffix}.",
                    f"make separate {shell_tool} tool calls instead (for git in another repo, use 'git -C /path' instead of 'cd /path && git').",
                    f"re-run each step as its own {shell_tool} call.",
                ),
                "and",
                original_command,
                cfg,
            ),
            False,
        )

    if scan.has_or:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Simple Bash commands only",
                    f"Don't use '||' to chain commands{in_wrapper_suffix}.",
                    f"make separate {shell_tool} tool calls instead.",
                    f"re-run each command individually via {shell_tool}.",
                ),
                "or",
                original_command,
                cfg,
            ),
            False,
        )

    if scan.has_semicolon and not allow_semicolon:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Simple Bash commands only",
                    f"Don't use ';' to chain commands{in_wrapper_suffix}.",
                    f"make separate {shell_tool} tool calls instead.",
                    f"re-run each command individually via {shell_tool}.",
                ),
                "semicolon",
                original_command,
                cfg,
            ),
            False,
        )

    if scan.has_subshell:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Simple Bash commands only",
                    f"Don't use '$(...)' command substitution{in_wrapper_suffix}.",
                    f"for commit messages, write to a temp file with {write_tool} and use 'git commit -F'; for other values, compute in a prior step.",
                    f"re-run the command without '$(...)' via {shell_tool}.",
                ),
                "subshell",
                original_command,
                cfg,
            ),
            False,
        )

    if scan.has_backtick:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Simple Bash commands only",
                    f"Don't use backtick command substitution{in_wrapper_suffix}.",
                    f"for commit messages, write to a temp file with {write_tool} and use 'git commit -F'; for literal backticks, use single quotes or escape them.",
                    f"re-run the command without unescaped backticks via {shell_tool}.",
                ),
                "backtick",
                original_command,
                cfg,
            ),
            False,
        )

    # Extract executable commands per pipeline segment for subshell wrappers & package runners
    segment_commands: list[list[tuple[str, list[_ShellWord]]]] = [
        list(_iter_executable_commands(seg)) for seg in scan.segments
    ]

    # Inspect explicit subshell wrappers (sh, bash, zsh, dash, ksh, fish, ash,
    # cmd/cmd.exe, pwsh/powershell/powershell.exe, eval, exec, xargs/find -exec)
    if depth < _MAX_WRAPPER_DEPTH:
        for seg_cmds in segment_commands:
            for sub_cmd, sub_args in seg_cmds:
                extracted = _extract_subshell_payload(sub_cmd, sub_args)
                if extracted is None:
                    continue
                inner_label, inner_script, inner_allow_semi, inner_is_cmd = extracted
                inner_verdict, _ = _evaluate_command_body(
                    inner_script,
                    original_command=original_command,
                    shell_tool=shell_tool,
                    read_tool=read_tool,
                    write_tool=write_tool,
                    file_ops_enabled=file_ops_enabled,
                    cfg=cfg,
                    allow_semicolon=inner_allow_semi,
                    is_cmd=inner_is_cmd,
                    wrapper_label=inner_label,
                    depth=depth + 1,
                )
                if inner_verdict is not None:
                    return inner_verdict, False

    # 7. Universal: Managed CLI Tools — package-runner check (MUST run BEFORE _ALLOWLIST_EXACT!)
    for seg_cmds in segment_commands:
        for seg_cmd, seg_args in seg_cmds:
            runner_hit = _detect_package_runner(seg_cmd, seg_args)
            if runner_hit is not None:
                return (
                    _violation(
                        _format_diagnostic(
                            "Managed CLI Tools (CLAUDE.md)",
                            f"Package runner '{runner_hit}' detected in command position{in_wrapper_suffix} (never invoke tools via npx, bunx, npm exec, or npm x).",
                            "invoke the globally installed CLI directly by name, or check /tool-registry and /tool-eval before installing.",
                            f"re-run the command directly with the installed binary via {shell_tool}.",
                        ),
                        "package-runner",
                        original_command,
                        cfg,
                    ),
                    False,
                )

    # 8. Universal: USO Simple Bash commands only — globs in destructive rm (runs BEFORE allowlist)
    for seg_cmds in segment_commands:
        for seg_cmd, seg_args in seg_cmds:
            if seg_cmd == "rm" and any("*" in tok.text or "?" in tok.text for tok in seg_args):
                return (
                    _violation(
                        _format_diagnostic(
                            "USO: Simple Bash commands only",
                            f"Don't use glob patterns (*, ?) with 'rm'{in_wrapper_suffix}.",
                            "write a cleanup script listing the specific files in session scratch, execute it, then clean up.",
                            f"re-run with explicit file paths or a scratch cleanup script via {shell_tool}.",
                        ),
                        "glob-rm",
                        original_command,
                        cfg,
                    ),
                    False,
                )

    # First-word allowlist (legitimate shell tools, evaluated after all universal checks)
    first_seg_cmds = segment_commands[0] if segment_commands else []
    first_word = first_seg_cmds[0][0] if first_seg_cmds else ""
    if first_word in _ALLOWLIST_EXACT or first_word.startswith(_ALLOWLIST_PREFIXES):
        return None, True

    # Capability gate: skip Dedicated File-Op Tool checks on harnesses lacking dedicated read/write tools
    if not file_ops_enabled:
        return None, False

    # 9-11. Dedicated File-Op Tool checks: standalone file-reading utilities (unquoted pipelines allowed)
    has_pipe = scan.has_unquoted_pipe
    if first_word == "cat" and not has_pipe:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Dedicated tools",
                    f"Don't use standalone 'cat' to read files{in_wrapper_suffix}.",
                    f"use the {read_tool} tool instead (provides line numbers and handles large files better).",
                    f"re-run the file read with the {read_tool} tool.",
                ),
                "cat",
                original_command,
                cfg,
            ),
            False,
        )
    if first_word == "head" and not has_pipe:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Dedicated tools",
                    f"Don't use standalone 'head' to read files{in_wrapper_suffix}.",
                    f"use the {read_tool} tool with offset/limit parameters instead (e.g., limit=20 for the first 20 lines).",
                    f"re-run the bounded read with the {read_tool} tool.",
                ),
                "head",
                original_command,
                cfg,
            ),
            False,
        )
    if first_word == "tail" and not has_pipe:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Dedicated tools",
                    f"Don't use standalone 'tail' to read files{in_wrapper_suffix}.",
                    f"use the {read_tool} tool with offset parameter instead (e.g., offset=100 to start from line 100).",
                    f"re-run the offset read with the {read_tool} tool.",
                ),
                "tail",
                original_command,
                cfg,
            ),
            False,
        )

    # Note: grep, find, glob, and ls are explicitly allowed (Incident #51 — Antigravity
    # and harnesses without native Grep/Glob rely on shell search).

    # 12. Dedicated File-Op Tool check: sed (unquoted pipelines and single-line #82 sed -n allowed)
    if first_word == "sed" and not has_pipe:
        if not (newline_count == 0 and _SED_READONLY_RE.match(normalized_cmd.strip())):
            return (
                _violation(
                    _format_diagnostic(
                        "USO: Dedicated tools",
                        f"Don't use standalone 'sed' to modify files{in_wrapper_suffix}.",
                        f"use the {write_tool} tool for edits, or Perl for non-trivial string manipulation (read-only single-line \"sed -n 'N,Mp' file\" is allowed; {read_tool} is preferred).",
                        f"re-run the edit with {write_tool} or the read with {read_tool}.",
                    ),
                    "sed",
                    original_command,
                    cfg,
                ),
                False,
            )

    # 13. Dedicated File-Op Tool check: awk (unquoted pipelines allowed)
    if first_word == "awk" and not has_pipe:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Dedicated tools",
                    f"Don't use standalone 'awk' to process files{in_wrapper_suffix}.",
                    f"use the {read_tool} tool to inspect files, or Perl for string manipulation (USO: Perl for string manipulation).",
                    f"re-run with {read_tool} or a Perl command.",
                ),
                "awk",
                original_command,
                cfg,
            ),
            False,
        )

    # 14. Dedicated File-Op Tool check: quote-aware echo/printf redirection on first line
    if first_word in ("echo", "printf") and scan.has_unquoted_gt_first_line:
        return (
            _violation(
                _format_diagnostic(
                    "USO: Dedicated tools",
                    f"Don't use echo/printf redirection to write files{in_wrapper_suffix}.",
                    f"use the {write_tool} tool instead (handles encoding and permissions correctly).",
                    f"re-run the file write with the {write_tool} tool.",
                ),
                "echo-redirect",
                original_command,
                cfg,
            ),
            False,
        )

    return None, False


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Evaluate a shell CanonicalEvent against universal and capability-gated checks."""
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
    file_ops_enabled = _should_run_file_op_checks(event.harness, ctx, cfg)

    verdict, is_allowlisted = _evaluate_command_body(
        command,
        original_command=command,
        shell_tool=shell_tool,
        read_tool=read_tool,
        write_tool=write_tool,
        file_ops_enabled=file_ops_enabled,
        cfg=cfg,
    )
    if verdict is not None:
        return verdict

    # Preserve silent allow (no hook_fire telemetry) for allowlisted first-word commands
    if is_allowlisted:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=default_mode)

    metadata: dict[str, Any] = {} if file_ops_enabled else {"file_op_checks_skipped": True}
    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode=default_mode,
        telemetry=[{"type": "hook_fire", "src": "sog", "d": {"result": "allow"}}],
        metadata=metadata,
    )


__all__ = [
    "DEDICATED_FILE_OP_CHECKS",
    "DEFAULT_CHECK_MODES",
    "HOOK_ID",
    "SUBSHELL_WRAPPERS",
    "UNIVERSAL_CHECKS",
    "evaluate",
]
