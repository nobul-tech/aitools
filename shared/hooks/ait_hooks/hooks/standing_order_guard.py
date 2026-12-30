"""ait_hooks.hooks.standing_order_guard -- capability-aware shell standing-order guard.

Intent:
    Purpose: Enforce aitools user standing orders (USO: simple shell commands,
    scratch files for 4+ line scripts, inline heredoc discipline, Managed CLI
    Tools package-runner ban, and dedicated tools for file operations) across
    every supported AI coding harness via `CanonicalEvent`, scanning
    `event.command` ONLY, cleanly separating Universal Shell Discipline &
    Package Runner checks (all harnesses, including Codex) from Dedicated
    File-Op Tool checks (gated dynamically on harness read/write capabilities
    so harnesses lacking dedicated file tools such as Codex are not forced into
    false violations), using a general POSIX quote-aware shell scanner with an
    explicit subshell-wrapper denylist, preserving Incident #51 (`grep`/`find`
    allowed), Incident #82 (single-line read-only `sed -n` exemption), and the
    PowerShell `;` + escape-backtick exemptions (`cross-platform.md`,
    `hook-rollout.md`, RFI `e7bd-23`), and emitting 4-part actionable
    diagnostics (`rule/owner`, `defect`, `repair`, `retest`).
    Scope: All 15 standing-order checks (9 universal + 6 capability-gated
    dedicated file-op checks), per-line POSIX quote-aware scanner, subshell-
    wrapper denylist, capability gating, per-check/hook observe vs. enforce
    mode resolution, and structured telemetry (`src: "sog"`). NOT harness wire
    formatting (`adapters/`) or manifest dispatch (`registry.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Architecture:
    1. Universal Shell Discipline & Package Runner checks (`UNIVERSAL_CHECKS`)
       apply on EVERY harness (including Codex): `scratch`, `and`, `or`,
       `semicolon`, `subshell`, `backtick`, `heredoc`, `package-runner`,
       `glob-rm`.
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
    1. Stdin pipes into shells (`base64 -d | sh`, `printf '...' | bash`):
       inline 4+ line heredocs are caught by `scratch`, 1-3 line unquoted
       heredocs (`<<`, `<<-`) are caught by `heredoc`, and literal here-strings
       into shell wrappers (`bash <<< '...'`) are inspected statically, but
       arbitrary stdin pipes cannot be decoded without running the producer.
    2. Variable and dynamic indirection (`cmd=npx; $cmd foo`, `op="&&"; eval "$a $op $b"`):
       runtime variable expansion is not evaluated (literal `eval '...'` strings
       are inspected statically).
    3. Script-interpreter indirection (`python3 -c 'os.system(...)'`,
       `node -e 'execSync(...)'`, `perl -e 'system(...)'`): intentionally not
       parsed as shell code so embedded quotes/operators do not false-positive.
    4. Encoded shell payloads (`pwsh -EncodedCommand <base64>`): opaque base64
       payloads are not decoded statically.
    5. Non-POSIX dialect syntax: shell-specific operators outside POSIX quoting
       (e.g., `cmd.exe` single `&` chaining and `^` escapes; PowerShell
       backtick-escaped quotes such as `` `" `` inside double quotes) are
       approximated rather than fully emulated (PowerShell escape backticks
       inside `pwsh`/`powershell` inline commands are exempt per RFI `e7bd-23`,
       while outer POSIX double-quoted backticks and nested POSIX shells remain
       blocked).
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
    "heredoc",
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
    # Widening checks start in observe per hook-rollout.md (4+ line heredocs still enforce via scratch)
    "heredoc": "observe",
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
_MAX_ENV_SPLIT_DEPTH = 2

# Read-only sed exemption (Incident #82): single-line `[ENV=VAL ...] sed -n '<addr>p' <file>...`
# Address must be N, $, N,M, N,$, etc. followed by p (optionally single-quoted);
# every later argument must not start with '-' (no -i/--in-place) and may not
# contain shell redirection/chaining metacharacters (< > | ; &).
_LEADING_ENV_PREFIX_RE = re.compile(
    r"^(?:[A-Za-z_][A-Za-z0-9_]*=(?:'[^']*'|\"(?:\\.|[^\"\\])*\"|[^\s<>|;&'\"]*)[ \t]+)+"
)
_SED_READONLY_RE = re.compile(
    r"^sed[ \t]+-n[ \t]+"
    r"(?:'(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p'|(?:[0-9]+|\$)(?:,(?:[0-9]+|\$))?p)"
    r"(?:[ \t]+[^-\s<>|;&'][^\s<>|;&]*)+[ \t]*$"
)

_ENV_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
_PATH_SPLIT_RE = re.compile(r"[/\\]")
_WIN_EXE_SUFFIXES: tuple[str, ...] = (".exe", ".cmd", ".bat", ".ps1")
_HEX_CHARS: frozenset[str] = frozenset("0123456789abcdefABCDEF")
_OCT_CHARS: frozenset[str] = frozenset("01234567")

_ENV_ARG_FLAGS: frozenset[str] = frozenset({"-u", "--unset", "-C", "--chdir", "-P"})
_NICE_ARG_FLAGS: frozenset[str] = frozenset({"-n", "--adjustment"})
_SUDO_ARG_FLAGS: frozenset[str] = frozenset(
    {
        "-u",
        "--user",
        "-g",
        "--group",
        "-C",
        "--close-from",
        "-D",
        "--chdir",
        "-h",
        "--host",
        "-p",
        "--prompt",
        "-r",
        "--role",
        "-t",
        "--type",
        "-T",
        "--command-timeout",
        "-U",
        "--other-user",
        "-c",
    }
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
        "-L",
        "--location",
        "--call",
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
        "--package",
    }
)
_POSIX_SHELL_ARG_FLAGS: frozenset[str] = frozenset(
    {"-o", "+o", "-O", "+O", "--rcfile", "--init-file"}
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
_PWSH_COMMAND_PREFIXES: tuple[str, ...] = ("-c:", "-cmd:", "-command:", "/c:", "/command:")
_PWSH_ENCODED_FLAGS: frozenset[str] = frozenset({"-encodedcommand", "-enc", "-ec", "-e"})
_FIND_EXEC_FLAGS: frozenset[str] = frozenset({"-exec", "-execdir", "-ok", "-okdir"})

_ANSI_C_SIMPLE_ESCAPES: dict[str, str] = {
    "a": "\a",
    "b": "\b",
    "e": "\x1b",
    "E": "\x1b",
    "f": "\f",
    "n": "\n",
    "r": "\r",
    "t": "\t",
    "v": "\v",
    "\\": "\\",
    "'": "'",
    '"': '"',
    "?": "?",
}

# Cache for manifest `capabilities` reads keyed by (manifest_path, mtime_ns, size).
_MANIFEST_CAPS_CACHE: dict[tuple[str, int, int], dict[str, Any]] = {}


@dataclass(frozen=True)
class _ShellWord:
    """Single lexed shell word with quote and env-assignment provenance."""

    text: str
    was_quoted: bool
    is_env_assignment: bool = False


@dataclass(frozen=True)
class _SegmentScan:
    """One command segment inside a logical line plus any attached here-strings."""

    words: tuple[_ShellWord, ...]
    here_strings: tuple[_ShellWord, ...] = ()


@dataclass(frozen=True)
class _LineScan:
    """One logical command line (delimited by unquoted newlines)."""

    segments: tuple[_SegmentScan, ...]
    has_unquoted_pipe: bool
    has_unquoted_gt: bool
    has_heredoc: bool


@dataclass(frozen=True)
class _ScanResult:
    """Result of quote-aware POSIX (or cmd.exe) shell lexical scanning."""

    has_and: bool
    has_or: bool
    has_semicolon: bool
    has_subshell: bool
    has_backtick: bool
    has_heredoc: bool
    lines: tuple[_LineScan, ...]


def _tool_name(harness: str, capability: Capability) -> str:
    """Resolve harness-native display name for capability, falling back safely."""
    try:
        return get_adapter(harness).tool_display_name(capability)
    except KeyError:
        return _FALLBACK_TOOL_NAMES.get(capability, "tool")


def _format_diagnostic(rule_owner: str, defect: str, repair: str, retest: str) -> str:
    """Format a 4-part actionable diagnostic (`rule/owner`, `defect`, `repair`, `retest`)."""
    return f"{rule_owner} --: {defect} Repair: {repair} Retest: {retest}"


def _normalize_cmd_name(word_text: str) -> str:
    """Extract lowercase command basename across POSIX/Windows paths and suffixes."""
    if not word_text:
        return ""
    base = _PATH_SPLIT_RE.split(word_text)[-1].lower()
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


def _decode_ansi_c_escape(cmd: str, backslash_idx: int) -> tuple[str, int]:
    """Decode one ANSI-C `$'...'` escape starting at `backslash_idx`, returning `(text, next_idx)`."""
    n = len(cmd)
    if backslash_idx + 1 >= n:
        return "\\", n
    nxt = cmd[backslash_idx + 1]
    simple = _ANSI_C_SIMPLE_ESCAPES.get(nxt)
    if simple is not None:
        return simple, backslash_idx + 2
    if nxt == "x":
        end = backslash_idx + 2
        while end < n and end < backslash_idx + 4 and cmd[end] in _HEX_CHARS:
            end += 1
        if end > backslash_idx + 2:
            return chr(int(cmd[backslash_idx + 2 : end], 16)), end
        return "\\x", backslash_idx + 2
    if nxt in ("u", "U"):
        max_len = 4 if nxt == "u" else 8
        end = backslash_idx + 2
        while end < n and end < backslash_idx + 2 + max_len and cmd[end] in _HEX_CHARS:
            end += 1
        if end > backslash_idx + 2:
            codepoint = int(cmd[backslash_idx + 2 : end], 16)
            if 0 <= codepoint <= 0x10FFFF:
                return chr(codepoint), end
        return "\\" + nxt, backslash_idx + 2
    if nxt in _OCT_CHARS:
        end = backslash_idx + 1
        while end < n and end < backslash_idx + 4 and cmd[end] in _OCT_CHARS:
            end += 1
        return chr(int(cmd[backslash_idx + 1 : end], 8) & 0xFF), end
    return "\\" + nxt, backslash_idx + 2


def _scan_shell_command(command: str, *, is_cmd: bool = False) -> _ScanResult:
    """Scan a shell command with per-line POSIX quote semantics (or cmd.exe mode).

    - Single quotes `'...'` (POSIX): every character is literal until the next `'`
      (`\\` is NOT an escape inside `'...'`).
    - ANSI-C single quotes `$'...'` (POSIX): decodes `\\n`, `\\xHH`, `\\'`, etc.;
      shell operators remain literal at the outer level and are inspected if
      passed to a subshell wrapper.
    - Double quotes `"..."`: `;`, `&&`, `||`, `|`, `>`, `<<` are literal;
      unescaped `` ` `` and `$(` still execute in POSIX shells and ARE flagged,
      whereas backslash-escaped `` \\` `` and `\\$(` are literal.
    - Unclosed quotes fail safe: the unclosed tail is scanned as unquoted text.
    - Unquoted newlines start a new logical command line with isolated pipe,
      redirect, and allowlist tracking.
    - Unquoted Windows drive paths (`C:\\...`) preserve backslashes so executable
      basenames normalize cleanly.
    - In `cmd.exe` mode (`is_cmd=True`), single quotes do not quote operators.
    """
    cmd = command.replace("\r\n", "\n").replace("\r", "\n")
    n = len(cmd)
    i = 0

    has_and = False
    has_or = False
    has_semicolon = False
    has_subshell = False
    has_backtick = False
    has_heredoc = False

    completed_lines: list[_LineScan] = []
    cur_line_segments: list[_SegmentScan] = []
    cur_line_pipe = False
    cur_line_gt = False
    cur_line_heredoc = False

    cur_seg_words: list[_ShellWord] = []
    cur_here_strings: list[_ShellWord] = []
    pending_redirect = ""  # "", "target", "here_string", "fd_dup_gt"

    cur_chars: list[str] = []
    cur_quoted = False
    in_word = False
    first_eq_idx: int | None = None
    quoted_before_eq = False

    def reset_word_buf() -> None:
        nonlocal cur_chars, cur_quoted, in_word, first_eq_idx, quoted_before_eq
        cur_chars = []
        cur_quoted = False
        in_word = False
        first_eq_idx = None
        quoted_before_eq = False

    def is_unquoted_fd_word() -> bool:
        return in_word and not cur_quoted and bool(cur_chars) and all("0" <= c <= "9" for c in cur_chars)

    def flush_word() -> None:
        nonlocal pending_redirect, cur_line_gt
        if not in_word:
            return
        text = "".join(cur_chars)
        is_env = (
            first_eq_idx is not None
            and not quoted_before_eq
            and bool(_ENV_ASSIGN_RE.match("".join(cur_chars[: first_eq_idx + 1])))
        )
        word = _ShellWord(text=text, was_quoted=cur_quoted, is_env_assignment=is_env)
        reset_word_buf()

        if pending_redirect == "here_string":
            cur_here_strings.append(word)
            pending_redirect = ""
        elif pending_redirect == "fd_dup_gt":
            if text != "-" and not text.isdigit():
                cur_line_gt = True
            pending_redirect = ""
        elif pending_redirect == "target":
            pending_redirect = ""
        else:
            cur_seg_words.append(word)

    def new_segment() -> None:
        nonlocal pending_redirect, cur_seg_words, cur_here_strings
        flush_word()
        pending_redirect = ""
        if cur_seg_words or cur_here_strings:
            cur_line_segments.append(_SegmentScan(tuple(cur_seg_words), tuple(cur_here_strings)))
            cur_seg_words = []
            cur_here_strings = []

    def new_line() -> None:
        nonlocal cur_line_segments, cur_line_pipe, cur_line_gt, cur_line_heredoc
        new_segment()
        if cur_line_segments or cur_line_pipe or cur_line_gt or cur_line_heredoc:
            completed_lines.append(
                _LineScan(
                    segments=tuple(cur_line_segments),
                    has_unquoted_pipe=cur_line_pipe,
                    has_unquoted_gt=cur_line_gt,
                    has_heredoc=cur_line_heredoc,
                )
            )
            cur_line_segments = []
            cur_line_pipe = False
            cur_line_gt = False
            cur_line_heredoc = False

    while i < n:
        ch = cmd[i]

        if ch == "\n":
            new_line()
            i += 1
            continue

        if ch in (" ", "\t"):
            flush_word()
            i += 1
            continue

        # POSIX unquoted shell comment at word boundary
        if not is_cmd and ch == "#" and not in_word:
            end = cmd.find("\n", i)
            i = n if end == -1 else end
            continue

        # Backslash escape outside quotes (POSIX), preserving unquoted Windows drive paths (C:\...)
        if not is_cmd and ch == "\\":
            if (
                not cur_quoted
                and len(cur_chars) >= 2
                and cur_chars[0].isalpha()
                and cur_chars[1] == ":"
                and i + 1 < n
                and cmd[i + 1] not in (" ", "\t", "\n", '"', "'")
            ):
                cur_chars.append("\\")
                in_word = True
                i += 1
                continue
            if i + 1 < n:
                nxt = cmd[i + 1]
                if nxt == "\n":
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
            closed = False
            while j < n:
                c = cmd[j]
                if c == "\\" and j + 1 < n:
                    decoded, j = _decode_ansi_c_escape(cmd, j)
                    ansi_chars.append(decoded)
                    continue
                if c == "'":
                    closed = True
                    break
                ansi_chars.append(c)
                j += 1
            if closed:
                if first_eq_idx is None:
                    quoted_before_eq = True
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
                if first_eq_idx is None:
                    quoted_before_eq = True
                cur_chars.append(cmd[i + 1 : end])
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
            dq_subshell = False
            dq_backtick = False
            closed = False
            while j < n:
                c = cmd[j]
                if not is_cmd and c == "\\" and j + 1 < n:
                    nxt = cmd[j + 1]
                    if nxt in ("\\", '"', "$", "`", "\n"):
                        if nxt != "\n":
                            dq_chars.append(nxt)
                        j += 2
                        continue
                    dq_chars.append("\\")
                    j += 1
                    continue
                if c == '"':
                    closed = True
                    break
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
                if first_eq_idx is None:
                    quoted_before_eq = True
                cur_chars.append("".join(dq_chars))
                cur_quoted = True
                in_word = True
                i = j + 1
                continue
            # Unclosed double quote -> fail safe: scan tail unquoted
            i = q_start + 1
            continue

        # Unquoted compound & command-substitution operators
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

        # Combined stdout+stderr redirect (&> / &>>)
        if not is_cmd and ch == "&" and i + 1 < n and cmd[i + 1] == ">":
            flush_word()
            cur_line_gt = True
            pending_redirect = "target"
            i += 3 if cmd.startswith("&>>", i) else 2
            continue

        # Background control operator (&)
        if not is_cmd and ch == "&":
            new_segment()
            i += 1
            continue

        # Pipe (| or |&)
        if ch == "|":
            cur_line_pipe = True
            new_segment()
            i += 2 if (not is_cmd and i + 1 < n and cmd[i + 1] == "&") else 1
            continue

        # Subshell grouping delimiters outside $(...)
        if not is_cmd and ch in ("(", ")"):
            new_segment()
            i += 1
            continue

        # Output redirections (>, >>, >|, >&, >(...))
        if ch == ">":
            had_fd = is_unquoted_fd_word()
            if had_fd:
                reset_word_buf()
            else:
                flush_word()
            if not is_cmd and i + 1 < n and cmd[i + 1] == "(":
                cur_line_pipe = True
                new_segment()
                i += 2
                continue
            if not is_cmd and cmd.startswith(">|", i):
                cur_line_gt = True
                pending_redirect = "target"
                i += 2
                continue
            if cmd.startswith(">>", i):
                cur_line_gt = True
                pending_redirect = "target"
                i += 2
                continue
            if not is_cmd and cmd.startswith(">&", i):
                pending_redirect = "target" if had_fd else "fd_dup_gt"
                i += 2
                continue
            cur_line_gt = True
            pending_redirect = "target"
            i += 1
            continue

        # Input redirections, heredocs, and here-strings (<, <&, <>, <<, <<-, <<<, <(...))
        if not is_cmd and ch == "<":
            had_fd = is_unquoted_fd_word()
            if had_fd:
                reset_word_buf()
            else:
                flush_word()
            if i + 1 < n and cmd[i + 1] == "(":
                cur_line_pipe = True
                new_segment()
                i += 2
                continue
            if cmd.startswith("<<<", i):
                pending_redirect = "here_string"
                i += 3
                continue
            if cmd.startswith("<<-", i):
                cur_line_heredoc = True
                has_heredoc = True
                pending_redirect = "target"
                i += 3
                continue
            if cmd.startswith("<<", i):
                cur_line_heredoc = True
                has_heredoc = True
                pending_redirect = "target"
                i += 2
                continue
            if cmd.startswith("<>", i):
                cur_line_gt = True
                pending_redirect = "target"
                i += 2
                continue
            if cmd.startswith("<&", i):
                pending_redirect = "target"
                i += 2
                continue
            pending_redirect = "target"
            i += 1
            continue

        if ch == "=" and first_eq_idx is None:
            first_eq_idx = len(cur_chars)

        cur_chars.append(ch)
        in_word = True
        i += 1

    new_line()
    return _ScanResult(
        has_and=has_and,
        has_or=has_or,
        has_semicolon=has_semicolon,
        has_subshell=has_subshell,
        has_backtick=has_backtick,
        has_heredoc=has_heredoc,
        lines=tuple(completed_lines),
    )


def _flatten_scan_words(scan: _ScanResult) -> list[_ShellWord]:
    """Flatten all positional words from a scan (used for `env -S` split-string expansion)."""
    out: list[_ShellWord] = []
    for line in scan.lines:
        for seg in line.segments:
            out.extend(seg.words)
    return out


def _unwrap_command_words(
    words: Sequence[_ShellWord],
    *,
    split_depth: int = 0,
) -> tuple[str, list[_ShellWord]]:
    """Strip leading env assignments and transparent command wrappers, returning `(cmd, args)`."""
    work = list(words)
    idx = 0

    while idx < len(work):
        word = work[idx]
        if word.is_env_assignment:
            idx += 1
            continue

        if not word.was_quoted and word.text == "!":
            idx += 1
            continue

        cmd = _normalize_cmd_name(word.text)

        if cmd == "builtin":
            idx += 1
            if idx < len(work) and work[idx].text == "--":
                idx += 1
            continue

        if cmd == "env":
            idx += 1
            expanded = False
            while idx < len(work):
                arg = work[idx]
                if arg.text == "--":
                    idx += 1
                    break
                if arg.text in ("-S", "--split-string") and idx + 1 < len(work) and split_depth < _MAX_ENV_SPLIT_DEPTH:
                    split_words = _flatten_scan_words(_scan_shell_command(work[idx + 1].text))
                    work = split_words + work[idx + 2 :]
                    idx = 0
                    split_depth += 1
                    expanded = True
                    break
                if arg.text.startswith("--split-string=") and split_depth < _MAX_ENV_SPLIT_DEPTH:
                    split_words = _flatten_scan_words(_scan_shell_command(arg.text.split("=", 1)[1]))
                    work = split_words + work[idx + 1 :]
                    idx = 0
                    split_depth += 1
                    expanded = True
                    break
                if arg.text in _ENV_ARG_FLAGS:
                    idx += 2
                    continue
                if arg.text.startswith("-") or arg.is_env_assignment:
                    idx += 1
                    continue
                break
            if expanded:
                continue
            continue

        if cmd == "command":
            # Critical negative control: `command -v npx` / `command -V bunx` is a lookup, not exec.
            look = idx + 1
            is_lookup = False
            while look < len(work):
                arg = work[look].text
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
                return cmd, list(work[idx + 1 :])
            idx = look
            continue

        if cmd in ("time", "nohup"):
            idx += 1
            while idx < len(work) and work[idx].text.startswith("-"):
                if work[idx].text == "--":
                    idx += 1
                    break
                idx += 1
            continue

        if cmd == "nice":
            idx += 1
            while idx < len(work) and (work[idx].text.startswith("-") or work[idx].text.startswith("+")):
                if work[idx].text == "--":
                    idx += 1
                    break
                if work[idx].text in _NICE_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            continue

        if cmd == "sudo":
            idx += 1
            while idx < len(work) and work[idx].text.startswith("-"):
                if work[idx].text == "--":
                    idx += 1
                    break
                if work[idx].text in _SUDO_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            continue

        if cmd == "exec":
            idx += 1
            while idx < len(work) and work[idx].text.startswith("-"):
                if work[idx].text == "--":
                    idx += 1
                    break
                if work[idx].text == "-a":
                    idx += 2
                    continue
                idx += 1
            continue

        if cmd == "timeout":
            idx += 1
            while idx < len(work) and work[idx].text.startswith("-"):
                if work[idx].text == "--":
                    idx += 1
                    break
                if work[idx].text in _TIMEOUT_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            # Skip mandatory duration positional argument
            if idx < len(work):
                idx += 1
            continue

        if cmd == "xargs":
            idx += 1
            while idx < len(work) and work[idx].text.startswith("-"):
                if work[idx].text == "--":
                    idx += 1
                    break
                if work[idx].text in _XARGS_ARG_FLAGS:
                    idx += 2
                    continue
                idx += 1
            continue

        return cmd, list(work[idx + 1 :])

    return "", []


def _iter_executable_commands(
    segment: _SegmentScan,
) -> Iterator[tuple[str, list[_ShellWord], tuple[_ShellWord, ...]]]:
    """Yield `(cmd, args, here_strings)` for a segment's command plus any `find -exec` subcommands."""
    cmd, args = _unwrap_command_words(segment.words)
    if not cmd:
        return
    yield cmd, args, segment.here_strings

    if cmd == "find":
        i = 0
        total = len(args)
        while i < total:
            if args[i].text in _FIND_EXEC_FLAGS:
                i += 1
                sub_words: list[_ShellWord] = []
                while i < total and args[i].text not in (";", "+"):
                    sub_words.append(args[i])
                    i += 1
                if sub_words:
                    sub_cmd, sub_args = _unwrap_command_words(sub_words)
                    if sub_cmd:
                        yield sub_cmd, sub_args, ()
            i += 1


def _extract_subshell_payload(
    cmd: str,
    args: Sequence[_ShellWord],
    here_strings: Sequence[_ShellWord] = (),
) -> tuple[str, str, bool, bool, bool] | None:
    """Return `(wrapper_label, script_text, allow_semicolon, allow_backtick, is_cmd)` if `cmd` runs an inline script."""
    if cmd in _POSIX_SHELL_WRAPPERS:
        i = 0
        total = len(args)
        saw_c = False
        while i < total:
            w = args[i].text
            if w == "--":
                i += 1
                if saw_c and i < total:
                    return (f"{cmd} -c", args[i].text, False, False, False)
                break
            if w in _POSIX_SHELL_ARG_FLAGS:
                i += 2
                continue
            if w == "--command":
                if i + 1 < total:
                    return (f"{cmd} --command", args[i + 1].text, False, False, False)
                return None
            if w.startswith("--command="):
                return (f"{cmd} --command", w.split("=", 1)[1], False, False, False)
            if w.startswith("--"):
                i += 1
                continue
            if w.startswith("+") and len(w) >= 2:
                i += 1
                continue
            if w.startswith("-") and len(w) >= 2:
                if "c" in w[1:]:
                    saw_c = True
                i += 1
                continue
            if saw_c:
                return (f"{cmd} -c", w, False, False, False)
            break
        if here_strings:
            return (f"{cmd} <<<", "\n".join(hs.text for hs in here_strings), False, False, False)
        return None

    if cmd in _PWSH_WRAPPERS:
        # PowerShell uses `;` for statements and `` ` `` as its escape character (not command
        # substitution), so inline pwsh/powershell payloads exempt `;` and `` ` `` (RFI e7bd-23)
        # while still blocking `&&`, `||`, `$(`, outer POSIX backticks, and nested POSIX shells.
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
                    payload = " ".join(w.text for w in args[i + 1 :])
                    return (f"{cmd} {args[i].text}", payload, True, True, False)
                return None
            matched_prefix = False
            for pref in _PWSH_COMMAND_PREFIXES:
                if low.startswith(pref):
                    first_part = args[i].text[len(pref) :]
                    parts = [p for p in [first_part, *(w.text for w in args[i + 1 :])] if p]
                    if parts:
                        return (f"{cmd} {pref.rstrip(':')}", " ".join(parts), True, True, False)
                    matched_prefix = True
                    break
            if matched_prefix:
                return None
            if low.startswith("-") or low.startswith("/"):
                i += 1
                continue
            # PowerShell default positional parameter is -Command (skip .ps1 script paths)
            if not low.endswith(".ps1"):
                payload = " ".join(w.text for w in args[i:])
                return (f"{cmd} (positional)", payload, True, True, False)
            return None
        if here_strings:
            return (f"{cmd} <<<", "\n".join(hs.text for hs in here_strings), True, True, False)
        return None

    if cmd in _CMD_WRAPPERS:
        i = 0
        total = len(args)
        while i < total:
            low = args[i].text.lower()
            if low in ("/c", "/k", "-c"):
                if i + 1 < total:
                    payload = " ".join(w.text for w in args[i + 1 :])
                    return (f"{cmd} {args[i].text}", payload, False, False, True)
                return None
            if low.startswith(("/c", "/k")) and len(args[i].text) > 2:
                first_part = args[i].text[2:]
                parts = [p for p in [first_part, *(w.text for w in args[i + 1 :])] if p]
                if parts:
                    return (f"{cmd} {args[i].text[:2]}", " ".join(parts), False, False, True)
                return None
            if low.startswith("/") or low.startswith("-"):
                i += 1
                continue
            break
        if here_strings:
            return (f"{cmd} <<<", "\n".join(hs.text for hs in here_strings), False, False, True)
        return None

    if cmd == "eval":
        start = 1 if args and args[0].text == "--" else 0
        if start < len(args):
            payload = " ".join(w.text for w in args[start:])
            return ("eval", payload, False, False, False)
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
            w = args[i].text
            if w == "--":
                return None
            if w in _NPM_ARG_FLAGS:
                i += 2
                continue
            if w.startswith("-"):
                i += 1
                continue
            subcmd = w.lower()
            if subcmd in ("exec", "x"):
                return f"npm {subcmd}"
            return None
    return None


def _is_readonly_sed(normalized_cmd: str, newline_count: int) -> bool:
    """Return True iff `normalized_cmd` is a single-line Incident #82 read-only `sed -n`."""
    if newline_count != 0:
        return False
    stripped = _LEADING_ENV_PREFIX_RE.sub("", normalized_cmd.strip())
    return bool(_SED_READONLY_RE.match(stripped))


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
    allow_backtick: bool = False,
    is_cmd: bool = False,
    wrapper_label: str = "",
    depth: int = 0,
) -> tuple[HookVerdict | None, bool]:
    """Evaluate one shell command string, returning `(verdict, all_lines_allowlisted)`."""
    normalized_cmd = command.replace("\r\n", "\n").replace("\r", "\n")
    newline_count = normalized_cmd.count("\n")
    in_wrapper_suffix = f" (inside '{wrapper_label}')" if wrapper_label else ""
    first_observe_verdict: HookVerdict | None = None

    def record_or_return(verdict: HookVerdict) -> HookVerdict | None:
        """Return immediately on enforce; defer observe verdicts so later enforce checks still block."""
        nonlocal first_observe_verdict
        if verdict.mode == "enforce":
            return verdict
        if first_observe_verdict is None:
            first_observe_verdict = verdict
        return None

    # 1. Universal: USO Scratch files for complex scripting (4+ lines / 3+ newlines)
    if newline_count >= 3:
        line_count = newline_count + 1
        v = _violation(
            _format_diagnostic(
                "USO: Scratch files",
                f"This command is ~{line_count} lines long{in_wrapper_suffix} (never inline long commands in {shell_tool}).",
                f"write it to a temp .sh or .ps1 file in your session scratch directory using {write_tool} and execute it with {shell_tool}.",
                f"re-run by executing the scratch script via a single {shell_tool} call.",
            ),
            "scratch",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    # 2-6. Universal: Quote-aware compound operators & command substitution
    scan = _scan_shell_command(normalized_cmd, is_cmd=is_cmd)

    if scan.has_and:
        v = _violation(
            _format_diagnostic(
                "USO: Simple Bash commands only",
                f"Don't use '&&' to chain commands{in_wrapper_suffix}.",
                f"make separate {shell_tool} tool calls instead (for git in another repo, use 'git -C /path' instead of 'cd /path && git').",
                f"re-run each step as its own {shell_tool} call.",
            ),
            "and",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    if scan.has_or:
        v = _violation(
            _format_diagnostic(
                "USO: Simple Bash commands only",
                f"Don't use '||' to chain commands{in_wrapper_suffix}.",
                f"make separate {shell_tool} tool calls instead.",
                f"re-run each command individually via {shell_tool}.",
            ),
            "or",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    if scan.has_semicolon and not allow_semicolon:
        v = _violation(
            _format_diagnostic(
                "USO: Simple Bash commands only",
                f"Don't use ';' to chain commands{in_wrapper_suffix}.",
                f"make separate {shell_tool} tool calls instead.",
                f"re-run each command individually via {shell_tool}.",
            ),
            "semicolon",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    if scan.has_subshell:
        v = _violation(
            _format_diagnostic(
                "USO: Simple Bash commands only",
                f"Don't use '$(...)' command substitution{in_wrapper_suffix}.",
                f"for commit messages, write to a temp file with {write_tool} and use 'git commit -F'; for other values, compute in a prior step.",
                f"re-run the command without '$(...)' via {shell_tool}.",
            ),
            "subshell",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    if scan.has_backtick and not allow_backtick:
        v = _violation(
            _format_diagnostic(
                "USO: Simple Bash commands only",
                f"Don't use backtick command substitution{in_wrapper_suffix}.",
                f"for commit messages, write to a temp file with {write_tool} and use 'git commit -F'; for literal backticks, use single quotes or escape them.",
                f"re-run the command without unescaped backticks via {shell_tool}.",
            ),
            "backtick",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    # Precompute executable commands for every segment of every logical line
    line_commands: list[tuple[_LineScan, list[list[tuple[str, list[_ShellWord], tuple[_ShellWord, ...]]]]]] = [
        (line_scan, [list(_iter_executable_commands(seg)) for seg in line_scan.segments])
        for line_scan in scan.lines
    ]

    # Inspect explicit subshell wrappers across every segment of every logical line
    if depth < _MAX_WRAPPER_DEPTH:
        for _, seg_cmd_lists in line_commands:
            for seg_cmds in seg_cmd_lists:
                for sub_cmd, sub_args, sub_hs in seg_cmds:
                    extracted = _extract_subshell_payload(sub_cmd, sub_args, sub_hs)
                    if extracted is None:
                        continue
                    inner_label, inner_script, inner_allow_semi, inner_allow_bt, inner_is_cmd = extracted
                    inner_verdict, _ = _evaluate_command_body(
                        inner_script,
                        original_command=original_command,
                        shell_tool=shell_tool,
                        read_tool=read_tool,
                        write_tool=write_tool,
                        file_ops_enabled=file_ops_enabled,
                        cfg=cfg,
                        allow_semicolon=inner_allow_semi,
                        allow_backtick=inner_allow_bt,
                        is_cmd=inner_is_cmd,
                        wrapper_label=inner_label,
                        depth=depth + 1,
                    )
                    if inner_verdict is not None:
                        if immediate := record_or_return(inner_verdict):
                            return immediate, False

    # 7. Universal: USO Scratch files — inline heredocs (<< / <<-, starts in observe; 4+ lines hit scratch first)
    if scan.has_heredoc:
        v = _violation(
            _format_diagnostic(
                "USO: Scratch files",
                f"Don't use inline heredocs ('<<' / '<<-') in {shell_tool}{in_wrapper_suffix}.",
                f"write file content or scripts to your session scratch directory with {write_tool} and pass the file path instead.",
                f"re-run without an inline heredoc via {shell_tool}.",
            ),
            "heredoc",
            original_command,
            cfg,
        )
        if immediate := record_or_return(v):
            return immediate, False

    # 8. Universal: Managed CLI Tools — package-runner check (MUST run BEFORE _ALLOWLIST_EXACT!)
    for _, seg_cmd_lists in line_commands:
        for seg_cmds in seg_cmd_lists:
            for seg_cmd, seg_args, _ in seg_cmds:
                runner_hit = _detect_package_runner(seg_cmd, seg_args)
                if runner_hit is not None:
                    v = _violation(
                        _format_diagnostic(
                            "Managed CLI Tools (CLAUDE.md)",
                            f"Package runner '{runner_hit}' detected in command position{in_wrapper_suffix} (never invoke tools via npx, bunx, npm exec, or npm x).",
                            "invoke the globally installed CLI directly by name, or check /tool-registry and /tool-eval before installing.",
                            f"re-run the command directly with the installed binary via {shell_tool}.",
                        ),
                        "package-runner",
                        original_command,
                        cfg,
                    )
                    if immediate := record_or_return(v):
                        return immediate, False

    # 9. Universal: USO Simple Bash commands only — globs in destructive rm (runs BEFORE allowlist)
    for _, seg_cmd_lists in line_commands:
        for seg_cmds in seg_cmd_lists:
            for seg_cmd, seg_args, _ in seg_cmds:
                if seg_cmd == "rm" and any("*" in w.text or "?" in w.text for w in seg_args):
                    v = _violation(
                        _format_diagnostic(
                            "USO: Simple Bash commands only",
                            f"Don't use glob patterns (*, ?) with 'rm'{in_wrapper_suffix}.",
                            "write a cleanup script listing the specific files in session scratch, execute it, then clean up.",
                            f"re-run with explicit file paths or a scratch cleanup script via {shell_tool}.",
                        ),
                        "glob-rm",
                        original_command,
                        cfg,
                    )
                    if immediate := record_or_return(v):
                        return immediate, False

    # Per-line allowlist & capability-gated Dedicated File-Op Tool checks
    all_lines_allowlisted = bool(line_commands)
    for line_scan, seg_cmd_lists in line_commands:
        if not seg_cmd_lists:
            all_lines_allowlisted = False
            continue

        # Piped lines allow file-op commands (e.g. `git log | head -n 5`); allowlist tracks pipe head.
        if line_scan.has_unquoted_pipe:
            first_seg_cmds = seg_cmd_lists[0]
            first_word = first_seg_cmds[0][0] if first_seg_cmds else ""
            if not (first_word in _ALLOWLIST_EXACT or first_word.startswith(_ALLOWLIST_PREFIXES)):
                all_lines_allowlisted = False
            continue

        # On a non-piped line, inspect every segment (e.g. `(cat file)` or `git status & cat file`).
        for seg_cmds in seg_cmd_lists:
            if not seg_cmds:
                all_lines_allowlisted = False
                continue
            seg_word = seg_cmds[0][0]
            if seg_word in _ALLOWLIST_EXACT or seg_word.startswith(_ALLOWLIST_PREFIXES):
                continue
            all_lines_allowlisted = False
            if not file_ops_enabled:
                continue

            # 10-12. Dedicated File-Op Tool checks: standalone file-reading utilities
            if seg_word == "cat":
                v = _violation(
                    _format_diagnostic(
                        "USO: Dedicated tools",
                        f"Don't use standalone 'cat' to read files{in_wrapper_suffix}.",
                        f"use the {read_tool} tool instead (provides line numbers and handles large files better).",
                        f"re-run the file read with the {read_tool} tool.",
                    ),
                    "cat",
                    original_command,
                    cfg,
                )
                if immediate := record_or_return(v):
                    return immediate, False
            elif seg_word == "head":
                v = _violation(
                    _format_diagnostic(
                        "USO: Dedicated tools",
                        f"Don't use standalone 'head' to read files{in_wrapper_suffix}.",
                        f"use the {read_tool} tool with offset/limit parameters instead (e.g., limit=20 for the first 20 lines).",
                        f"re-run the bounded read with the {read_tool} tool.",
                    ),
                    "head",
                    original_command,
                    cfg,
                )
                if immediate := record_or_return(v):
                    return immediate, False
            elif seg_word == "tail":
                v = _violation(
                    _format_diagnostic(
                        "USO: Dedicated tools",
                        f"Don't use standalone 'tail' to read files{in_wrapper_suffix}.",
                        f"use the {read_tool} tool with offset parameter instead (e.g., offset=100 to start from line 100).",
                        f"re-run the offset read with the {read_tool} tool.",
                    ),
                    "tail",
                    original_command,
                    cfg,
                )
                if immediate := record_or_return(v):
                    return immediate, False
            # Note: grep, find, glob, and ls are explicitly allowed (Incident #51 — Antigravity
            # and harnesses without native Grep/Glob rely on shell search).
            # 13. Dedicated File-Op Tool check: sed (single-line #82 sed -n allowed)
            elif seg_word == "sed":
                if not _is_readonly_sed(normalized_cmd, newline_count):
                    v = _violation(
                        _format_diagnostic(
                            "USO: Dedicated tools",
                            f"Don't use standalone 'sed' to modify files{in_wrapper_suffix}.",
                            f"use the {write_tool} tool for edits, or Perl for non-trivial string manipulation (read-only single-line \"sed -n 'N,Mp' file\" is allowed; {read_tool} is preferred).",
                            f"re-run the edit with {write_tool} or the read with {read_tool}.",
                        ),
                        "sed",
                        original_command,
                        cfg,
                    )
                    if immediate := record_or_return(v):
                        return immediate, False
            # 14. Dedicated File-Op Tool check: awk
            elif seg_word == "awk":
                v = _violation(
                    _format_diagnostic(
                        "USO: Dedicated tools",
                        f"Don't use standalone 'awk' to process files{in_wrapper_suffix}.",
                        f"use the {read_tool} tool to inspect files, or Perl for string manipulation (USO: Perl for string manipulation).",
                        f"re-run with {read_tool} or a Perl command.",
                    ),
                    "awk",
                    original_command,
                    cfg,
                )
                if immediate := record_or_return(v):
                    return immediate, False
            # 15. Dedicated File-Op Tool check: quote-aware echo/printf file redirection
            elif seg_word in ("echo", "printf") and line_scan.has_unquoted_gt:
                v = _violation(
                    _format_diagnostic(
                        "USO: Dedicated tools",
                        f"Don't use echo/printf redirection to write files{in_wrapper_suffix}.",
                        f"use the {write_tool} tool instead (handles encoding and permissions correctly).",
                        f"re-run the file write with the {write_tool} tool.",
                    ),
                    "echo-redirect",
                    original_command,
                    cfg,
                )
                if immediate := record_or_return(v):
                    return immediate, False

    if first_observe_verdict is not None:
        return first_observe_verdict, False

    return None, all_lines_allowlisted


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

    verdict, all_lines_allowlisted = _evaluate_command_body(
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

    # Preserve silent allow (no hook_fire telemetry) when every non-empty line is allowlisted
    if all_lines_allowlisted:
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
