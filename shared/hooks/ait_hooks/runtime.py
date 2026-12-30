"""ait_hooks.runtime -- safe-by-default runtime services for harness-agnostic hooks.

Intent:
    Purpose: Provide shared runtime context, corrupt-stdin-resilient JSON
    parsing, installed-only binary resolution (closing #196), session-ID-first
    scratch resolution, privacy-stripped UTC Z rotating file logging (5 MB x 5),
    RFC-0017 REQ-HEN-019 structured compliance JSONL logging with `durationMs`
    latency telemetry, atomic JSONL telemetry emission, atomic single-drain
    pending-context queueing, and per-harness mode lookup.
    Scope: RuntimeContext, resolve_home, build_runtime_context, find_git_root,
    parse_raw_stdin, resolve_installed_bin, resolve_session_dir,
    sanitize_for_log, emit_telemetry, emit_compliance_log, log_hook,
    enqueue_pending_context, drain_pending_context, and resolve_hook_mode.
    NOT event/verdict dataclasses (`ir.py`), temp state dirs (`state.py`),
    pre-emission wire validation (`lib/pre_emit.py`), or harness adapters
    (`adapters/`).
    Audience: `shared/hooks/dispatch.py`, `registry.py`, `lib/pre_emit.py`,
    adapters, hooks, tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import re
import time
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path
from typing import IO, Any

from ait_hooks.ir import CanonicalEvent, Mode
from ait_hooks.state import sanitize_token

LOG_MAX_BYTES = 5 * 1024 * 1024
LOG_BACKUP_COUNT = 5
COMPLIANCE_SCHEMA_VERSION = "1.0"
COMPLIANCE_LOG_FILENAME = "hook-compliance.jsonl"
MAX_LOG_MESSAGE_CHARS = 512
MAX_TELEMETRY_STR_CHARS = 512
_LOG_TRUNCATION_MARKER = "[truncated]"
_SAFE_SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$", re.ASCII)
_VALID_LOG_LEVELS = frozenset({"info", "ok", "warn", "error", "detail"})

# Exact 24 RFC-0007 REQ-HRN-108 / RFC-0042 REQ-HOK-608 invisible, directional,
# and line/paragraph separator code points (single source of truth shared with pre_emit.py).
BIDI_INVISIBLE_CODEPOINTS: frozenset[int] = frozenset(
    {
        0x061C,  # ARABIC LETTER MARK
        0x200B,  # ZERO WIDTH SPACE
        0x200C,  # ZERO WIDTH NON-JOINER
        0x200D,  # ZERO WIDTH JOINER
        0x200E,  # LEFT-TO-RIGHT MARK
        0x200F,  # RIGHT-TO-LEFT MARK
        0x2028,  # LINE SEPARATOR
        0x2029,  # PARAGRAPH SEPARATOR
        0x202A,  # LEFT-TO-RIGHT EMBEDDING
        0x202B,  # RIGHT-TO-LEFT EMBEDDING
        0x202C,  # POP DIRECTIONAL FORMATTING
        0x202D,  # LEFT-TO-RIGHT OVERRIDE
        0x202E,  # RIGHT-TO-LEFT OVERRIDE
        0x2060,  # WORD JOINER
        0x2061,  # FUNCTION APPLICATION
        0x2062,  # INVISIBLE TIMES
        0x2063,  # INVISIBLE SEPARATOR
        0x2064,  # INVISIBLE PLUS
        0x2065,  # RESERVED INVISIBLE FORMAT
        0x2066,  # LEFT-TO-RIGHT ISOLATE
        0x2067,  # RIGHT-TO-LEFT ISOLATE
        0x2068,  # FIRST STRONG ISOLATE
        0x2069,  # POP DIRECTIONAL ISOLATE
        0xFEFF,  # ZERO WIDTH NO-BREAK SPACE / BOM
    }
)

# NUL, C0 controls (excluding \t U+0009 and \n U+000A), DEL (U+007F), and C1 controls.
UNSAFE_CONTROL_CODEPOINTS: frozenset[int] = frozenset(
    {0x0000}
    | set(range(0x0001, 0x0009))
    | set(range(0x000B, 0x0020))
    | {0x007F}
    | set(range(0x0080, 0x00A0))
)

ALL_UNSAFE_CODEPOINTS: frozenset[int] = UNSAFE_CONTROL_CODEPOINTS | BIDI_INVISIBLE_CODEPOINTS
UNSAFE_STRIP_TABLE: dict[int, None] = {cp: None for cp in ALL_UNSAFE_CODEPOINTS}

_HOME_RIGHT_BOUNDARY = r"""(?=$|[/\\\s'"`,;:\)\]}>]|\.(?=$|\s))"""
_POSIX_HOME_RE = re.compile(
    r"""(?<![A-Za-z0-9_.-])(?:/Users|/home)/[^/\s'"`,;:\)\]}>]+(?<!\.)""" + _HOME_RIGHT_BOUNDARY
)
_WIN_HOME_RE = re.compile(
    r"""(?<![A-Za-z0-9_.-])[A-Za-z]:(?:\\{1,2}|/)(?i:Users)(?:\\{1,2}|/)[^/\\\s'"`,;:\)\]}>]+(?<!\.)"""
    + _HOME_RIGHT_BOUNDARY
)
_MSYS_HOME_RE = re.compile(
    r"""(?<![A-Za-z0-9_.-])/[A-Za-z]/(?i:Users)/[^/\s'"`,;:\)\]}>]+(?<!\.)""" + _HOME_RIGHT_BOUNDARY
)
_PEM_KEY_RE = re.compile(
    r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)"
)
_BEARER_CRED_RE = re.compile(r"(?i)\b(Bearer)\s+[A-Za-z0-9._~+/=-]{8,}")
_AUTH_TOKEN_CRED_RE = re.compile(r"(?i)\b(Authorization\s*:\s*Token)\s+[A-Za-z0-9._~+/=-]{8,}")
_BASIC_CRED_RE = re.compile(r"(?i)\b(Basic)\s+[A-Za-z0-9+/=]{12,}")
_URL_CRED_RE = re.compile(
    r"""((?<![A-Za-z0-9+.-])[A-Za-z][A-Za-z0-9+.-]{0,31}://)([^/\s@:?#'"]+):([^/\s@?#'"]+)@"""
)
_JWT_CRED_RE = re.compile(
    r"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"
)
_PREFIXED_CRED_RE = re.compile(
    r"\b(?:sk-ant-[A-Za-z0-9_-]{8,}"
    r"|sk-(?:proj-|live-|test-)?[A-Za-z0-9_-]{16,}"
    r"|(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{16,}"
    r"|github_pat_[A-Za-z0-9_]{20,}"
    r"|(?:AKIA|ASIA)[0-9A-Z]{16}"
    r"|AIza[0-9A-Za-z_-]{20,}"
    r"|xox[baprs]-[0-9A-Za-z-]{10,})\b"
)
_CRED_KEY_RE = re.compile(
    r"(?i:(?:"
    r"(?:password|passwd|secret|credentials?)"
    r"|(?:api|private|access|auth|signing|encryption|master|secret)[_-]?key"
    r"|token"
    r"))(?:$|[0-9_.-]|(?<=[a-z])(?=[A-Z]))"
)
_KV_PROSE_PREFIXES = frozenset(
    {
        "unexpected",
        "invalid",
        "missing",
        "unknown",
        "expected",
        "illegal",
        "bad",
        "extra",
        "unterminated",
    }
)
_TRAILING_WORD_RE = re.compile(r"(?<![A-Za-z0-9_])([A-Za-z]+)$")
_KV_CRED_RE = re.compile(
    r"(?i)"
    r"(?<![A-Za-z0-9_.-])"
    r"(?P<kq>['\"]?)"
    r"(?P<key>[A-Za-z0-9_.-]+)(?![A-Za-z0-9_.-])"
    r"(?P=kq)"
    r"(?P<sep>\s*[:=]\s*)"
    r"(?:"
    r'"(?P<dq>(?!\[REDACTED\])(?:\\.|[^"\\\r\n]){6,})(?P<dq_end>"?)'
    r"|'(?P<sq>(?!\[REDACTED\])(?:\\.|[^'\\\r\n]){6,})(?P<sq_end>'?)"
    r"|(?P<uq>(?!\[REDACTED\])[^\s'\",;}{\]\)]{6,})"
    r")"
)
_EMAIL_PII_RE = re.compile(
    r"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]{1,253}\.[A-Za-z]{2,63}\b"
)


def _redact_kv_match(match: re.Match[str]) -> str:
    key = match.group("key")
    if not _CRED_KEY_RE.search(key):
        return match.group(0)
    kq = match.group("kq")
    sep = match.group("sep")
    if not kq and ":" in sep and key.lower() == "token":
        lo = max(0, match.start() - 64)
        before = match.string[lo : match.start()].rstrip()
        prev_match = _TRAILING_WORD_RE.search(before)
        if prev_match and not (
            prev_match.start() == 0
            and lo > 0
            and (match.string[lo - 1].isalnum() or match.string[lo - 1] == "_")
        ):
            if prev_match.group(1).lower() in _KV_PROSE_PREFIXES:
                return match.group(0)
    if match.group("dq") is not None:
        return f'{kq}{key}{kq}{sep}"[REDACTED]{match.group("dq_end")}'
    if match.group("sq") is not None:
        return f"{kq}{key}{kq}{sep}'[REDACTED]{match.group('sq_end')}"
    return f"{kq}{key}{kq}{sep}[REDACTED]"


@dataclass
class RuntimeContext:
    """Resolved filesystem roots and session context for one hook dispatch."""

    harness: str
    home: Path
    hooks_root: Path
    bin_root: Path
    logs_root: Path
    project_root: Path | None = None
    session_dir: Path | None = None
    cwd: Path | None = None
    dispatch_start_ns: int | None = None


def resolve_home(
    env: Mapping[str, str] | None = None,
    *,
    is_windows: bool | None = None,
) -> Path:
    """Resolve user home directory with platform-appropriate env precedence.

    On Windows (`is_windows=True` or `os.name == "nt"`), prefers `USERPROFILE`
    over `HOME` (matching `Path.home()` and `scripts/register-hooks.py`),
    avoiding Git Bash / MSYS `HOME` mismatches. On POSIX, prefers `HOME` over
    `USERPROFILE`. Skips empty/whitespace-only values and falls back to
    `Path.home()`.
    """
    environ = env if env is not None else os.environ
    win = (os.name == "nt") if is_windows is None else is_windows
    keys = ("USERPROFILE", "HOME") if win else ("HOME", "USERPROFILE")
    for key in keys:
        raw = environ.get(key)
        if isinstance(raw, str) and raw.strip():
            return Path(raw.strip())
    return Path.home()


def _resolve_existing_dir(raw: str | Path | None) -> Path | None:
    """Return resolved Path iff `raw` is non-empty and refers to an existing directory."""
    if raw is None:
        return None
    if isinstance(raw, str) and not raw.strip():
        return None
    try:
        candidate = Path(raw).resolve()
        if candidate.is_dir():
            return candidate
    except OSError:
        return None
    return None


def _utc_now() -> str:
    """Return current UTC timestamp in `YYYY-MM-DDTHH:MM:SSZ` format."""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def find_git_root(cwd: str | Path | None) -> Path | None:
    """Locate the enclosing git repository or worktree root without spawning git."""
    if not cwd:
        return None
    try:
        current = Path(cwd).resolve()
    except OSError:
        return None
    if current.is_file():
        current = current.parent

    for directory in (current, *current.parents):
        git_marker = directory / ".git"
        try:
            if git_marker.exists():
                return directory
        except OSError:
            return None
    return None


def build_runtime_context(
    harness: str,
    *,
    hooks_root: Path | None = None,
    cwd: str | Path | None = None,
    event: CanonicalEvent | None = None,
    env: Mapping[str, str] | None = None,
    dispatch_start_ns: int | None = None,
) -> RuntimeContext:
    """Construct a RuntimeContext from environment and optional CanonicalEvent."""
    environ = env if env is not None else os.environ
    home = resolve_home(environ)
    aitools_root = home / ".aitools"

    resolved_hooks_root = hooks_root if hooks_root is not None else aitools_root / "hooks"
    bin_root = aitools_root / "bin"
    log_dir_override = environ.get("AITOOLS_LOG_DIR", "").strip()
    logs_root = Path(log_dir_override) if log_dir_override else aitools_root / "logs"

    effective_cwd = cwd if cwd is not None else (event.cwd if event is not None and event.cwd else None)
    resolved_cwd = _resolve_existing_dir(effective_cwd)
    project_root = find_git_root(effective_cwd) if effective_cwd else None

    ctx = RuntimeContext(
        harness=harness,
        home=home,
        hooks_root=resolved_hooks_root,
        bin_root=bin_root,
        logs_root=logs_root,
        project_root=project_root,
        session_dir=None,
        cwd=resolved_cwd,
        dispatch_start_ns=dispatch_start_ns,
    )
    if event is not None:
        ctx.session_dir = resolve_session_dir(event, ctx)
    return ctx


def parse_raw_stdin(stream: IO[bytes] | IO[str]) -> tuple[dict[str, Any], str | None]:
    """Safely read and parse a JSON object from stdin without ever raising.

    - Empty or whitespace-only input returns `({}, None)`.
    - Non-UTF-8 bytes are decoded with `errors="replace"`.
    - Truncated JSON, syntax errors, or non-object JSON return `({}, error_str)`.
    """
    try:
        raw = stream.read()
    except OSError as exc:
        return {}, f"stdin read error: {exc}"

    if isinstance(raw, bytes):
        text = raw.decode("utf-8", errors="replace")
    else:
        text = raw

    stripped = text.strip()
    if not stripped:
        return {}, None

    try:
        parsed = json.loads(stripped)
    except (json.JSONDecodeError, ValueError) as exc:
        return {}, f"invalid JSON on stdin: {exc}"

    if not isinstance(parsed, dict):
        return {}, f"expected JSON object on stdin, got {type(parsed).__name__}"

    return parsed, None


def resolve_installed_bin(name: str, ctx: RuntimeContext) -> Path | None:
    """Resolve an installed helper exclusively from `ctx.bin_root`.

    Security invariant (#196 / HAK-6): NEVER resolves or executes
    `<project_root>/scripts/<name>` or any path outside `ctx.bin_root`.
    Rejects empty names, '.', '..', and any path separators.
    """
    if not isinstance(name, str) or not name:
        return None
    if "/" in name or "\\" in name or "\x00" in name:
        return None
    if name in (".", ".."):
        return None

    candidate_rel = Path(name)
    if candidate_rel.name != name or candidate_rel.parts != (name,):
        return None

    candidate = ctx.bin_root / name
    try:
        if candidate.is_file():
            return candidate
    except OSError:
        return None
    return None


def _is_within_dir(candidate: Path, root: Path) -> bool:
    """Return True if candidate resolves strictly inside root."""
    try:
        resolved_root = root.resolve()
        resolved_cand = candidate.resolve()
    except OSError:
        return False
    return resolved_cand != resolved_root and resolved_cand.is_relative_to(resolved_root)


def resolve_session_dir(event: CanonicalEvent, ctx: RuntimeContext) -> Path | None:
    """Resolve the session scratch directory using session-ID-first precedence.

    Base root resolution (Incident #71): uses `ctx.project_root` when inside a
    git repo, otherwise falls back to `ctx.cwd` (if an existing directory),
    else `Path(event.cwd)` (if non-empty and an existing directory), else `None`.

    1. When `event.session_id` is non-empty:
       - Reject any ID containing characters outside `[A-Za-z0-9._-]` or '.'/'..'.
       - Prefer `<root>/.scratch/session-<id>` if it exists, else reuse an
         existing legacy `<root>/.scratch/session-<id[:10]>` directory, else
         return `<root>/.scratch/session-<id>`.
       - Never falls back to `.scratch/.current-session`.
    2. When `event.session_id == ""`:
       - Read `<root>/.scratch/.current-session` if present and verify it
         resolves strictly inside `<root>/.scratch/`.
    """
    base_root: Path | None = ctx.project_root
    if base_root is None and ctx.cwd is not None:
        base_root = _resolve_existing_dir(ctx.cwd)
    if base_root is None and event.cwd:
        base_root = _resolve_existing_dir(event.cwd)
    if base_root is None:
        return None

    scratch_root = base_root / ".scratch"

    if event.session_id:
        sid = event.session_id
        if sid in (".", "..") or not _SAFE_SESSION_ID_RE.fullmatch(sid):
            return None

        full_dir = scratch_root / f"session-{sid}"
        if full_dir.is_symlink() or not _is_within_dir(full_dir, scratch_root):
            return None

        if full_dir.is_dir():
            return full_dir

        legacy_prefix = sanitize_token(sid[:10], default="")
        if legacy_prefix:
            legacy_dir = scratch_root / f"session-{legacy_prefix}"
            if (
                legacy_dir != full_dir
                and _is_within_dir(legacy_dir, scratch_root)
                and legacy_dir.is_dir()
                and not legacy_dir.is_symlink()
            ):
                return legacy_dir

        return full_dir

    pointer_file = scratch_root / ".current-session"
    try:
        if pointer_file.is_symlink() or not pointer_file.is_file():
            return None
        raw_target = pointer_file.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return None

    if not raw_target:
        return None

    target_path = Path(raw_target)
    if not target_path.is_absolute():
        target_path = scratch_root / target_path

    if target_path.is_symlink() or not _is_within_dir(target_path, scratch_root):
        return None

    return target_path


def _rotate_log_file(log_path: Path, max_bytes: int, backup_count: int) -> None:
    """Rotate `<name>.log` -> `.log.1` .. `.log.<backup_count>` when oversized."""
    if backup_count <= 0:
        return
    try:
        size = log_path.stat().st_size
    except OSError:
        return
    if size < max_bytes:
        return

    oldest = log_path.parent / f"{log_path.name}.{backup_count}"
    try:
        if oldest.exists():
            os.unlink(oldest)
    except OSError:
        pass

    for idx in range(backup_count - 1, 0, -1):
        src = log_path.parent / f"{log_path.name}.{idx}"
        dst = log_path.parent / f"{log_path.name}.{idx + 1}"
        if src.exists():
            try:
                os.replace(src, dst)
            except OSError:
                pass

    try:
        os.replace(log_path, log_path.parent / f"{log_path.name}.1")
    except OSError:
        pass


@lru_cache(maxsize=32)
def _compiled_home_patterns(
    home_str: str,
    env_home: str,
    env_userprofile: str,
    is_win_os: bool,
) -> tuple[tuple[str, re.Pattern[str], bool], ...]:
    """Build and cache normalized home-directory replacement regexes (longest-first)."""
    raw_candidates: list[str] = []
    if home_str:
        raw_candidates.append(home_str)
        try:
            raw_candidates.append(str(Path(home_str).resolve()))
        except OSError:
            pass

    expanded = ""
    if is_win_os and env_userprofile.strip():
        expanded = env_userprofile.strip()
    elif not is_win_os and env_home.strip():
        expanded = env_home.strip()
    else:
        try:
            expanded = os.path.expanduser("~")
        except (OSError, RuntimeError):
            expanded = ""
    if isinstance(expanded, str) and expanded.strip() and expanded.strip() != "~":
        raw_candidates.append(expanded.strip())
        try:
            raw_candidates.append(str(Path(expanded.strip()).resolve()))
        except OSError:
            pass

    variant_ci: dict[str, bool] = {}

    def _add(val: str, ci: bool) -> None:
        if len(val) < 2:
            return
        if len(val) == 2 and val[1] == ":":
            return
        variant_ci[val] = variant_ci.get(val, False) or ci

    for cand in raw_candidates:
        trimmed = cand.rstrip("/\\")
        if len(trimmed) < 2:
            continue
        is_win_drive = len(trimmed) >= 3 and trimmed[0].isalpha() and trimmed[1] == ":"
        ci = is_win_drive or is_win_os
        posix_form = trimmed.replace("\\", "/")
        win_form = trimmed.replace("/", "\\")
        _add(trimmed, ci)
        _add(posix_form, ci)
        _add(win_form, ci)
        if "\\" in win_form:
            _add(win_form.replace("\\", "\\\\"), ci)
        if is_win_drive:
            _add(f"/{trimmed[0].lower()}{posix_form[2:]}", True)

    compiled: list[tuple[str, re.Pattern[str], bool]] = []
    for variant in sorted(variant_ci.keys(), key=len, reverse=True):
        ci = variant_ci[variant]
        flags = re.IGNORECASE if ci else 0
        pat = re.compile(
            r"""(?<![A-Za-z0-9_.-])""" + re.escape(variant) + _HOME_RIGHT_BOUNDARY,
            flags,
        )
        needle = variant.lower() if ci else variant
        compiled.append((needle, pat, ci))
    return tuple(compiled)


def sanitize_for_log(
    text: str,
    *,
    home: Path | str | None = None,
    max_chars: int = MAX_LOG_MESSAGE_CHARS,
) -> str:
    """Strip PII, user-home paths, credentials, and control/bidi chars for compliance/error logs.

    Implements RFC-0017 REQ-HEN-019 privacy protections:
    - Replaces user home paths (`home`, `os.path.expanduser("~")`, and generic
      `/Users/<user>`, `/home/<user>`, `C:\\Users\\<user>`, `/c/Users/<user>`) with `~`;
    - Redacts Bearer/Token/Basic/URL credentials, JWTs, PEM keys, provider API
      prefixes, and credential key=value assignments (including JSON-quoted and
      quoted delimiter values) with `[REDACTED]`;
    - Redacts email addresses with `[REDACTED_EMAIL]`;
    - Strips NUL, C0/C1/DEL control chars, lone UTF-16 surrogates, and all 24
      Unicode bidi/invisible characters;
    - Caps output length with `[truncated]` so raw file contents or full prompt
      bodies never land in logs.
    """
    raw = str(text)
    try:
        raw.encode("utf-8", errors="strict")
    except UnicodeEncodeError:
        raw = "".join("\ufffd" if 0xD800 <= ord(ch) <= 0xDFFF else ch for ch in raw)

    cleaned = raw.replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
    cleaned = cleaned.translate(UNSAFE_STRIP_TABLE)

    home_str = str(home).strip() if home is not None else ""
    patterns = _compiled_home_patterns(
        home_str,
        os.environ.get("HOME", ""),
        os.environ.get("USERPROFILE", ""),
        os.name == "nt",
    )
    cleaned_lower: str | None = None
    for needle, pat, ci in patterns:
        if ci:
            if cleaned_lower is None:
                cleaned_lower = cleaned.lower()
            if needle in cleaned_lower:
                cleaned = pat.sub("~", cleaned)
                cleaned_lower = None
        elif needle in cleaned:
            cleaned = pat.sub("~", cleaned)
            cleaned_lower = None

    cleaned = _POSIX_HOME_RE.sub("~", cleaned)
    cleaned = _WIN_HOME_RE.sub("~", cleaned)
    cleaned = _MSYS_HOME_RE.sub("~", cleaned)
    if "PRIVATE KEY-----" in cleaned:
        cleaned = _PEM_KEY_RE.sub("[REDACTED_PRIVATE_KEY]", cleaned)
    cleaned = _BEARER_CRED_RE.sub(r"\1 [REDACTED]", cleaned)
    cleaned = _AUTH_TOKEN_CRED_RE.sub(r"\1 [REDACTED]", cleaned)
    cleaned = _BASIC_CRED_RE.sub(r"\1 [REDACTED]", cleaned)
    if "://" in cleaned and "@" in cleaned:
        cleaned = _URL_CRED_RE.sub(r"\1\2:[REDACTED]@", cleaned)
    if ".eyJ" in cleaned:
        cleaned = _JWT_CRED_RE.sub("[REDACTED]", cleaned)
    cleaned = _PREFIXED_CRED_RE.sub("[REDACTED]", cleaned)
    if ":" in cleaned or "=" in cleaned:
        cleaned = _KV_CRED_RE.sub(_redact_kv_match, cleaned)
    if "@" in cleaned:
        cleaned = _EMAIL_PII_RE.sub("[REDACTED_EMAIL]", cleaned)

    if max_chars > 0 and len(cleaned) > max_chars:
        if max_chars <= len(_LOG_TRUNCATION_MARKER):
            return _LOG_TRUNCATION_MARKER[:max_chars]
        return cleaned[: max_chars - len(_LOG_TRUNCATION_MARKER)] + _LOG_TRUNCATION_MARKER
    return cleaned


def _sanitize_json_value(
    value: Any,
    *,
    home: Path | str | None,
    max_chars: int = MAX_TELEMETRY_STR_CHARS,
    depth: int = 0,
) -> Any:
    """Recursively sanitize string leaves in a JSONL telemetry/compliance record."""
    if depth >= 8:
        return sanitize_for_log(str(value), home=home, max_chars=max_chars)
    if isinstance(value, str):
        return sanitize_for_log(value, home=home, max_chars=max_chars)
    if isinstance(value, Mapping):
        return {
            str(k): _sanitize_json_value(v, home=home, max_chars=max_chars, depth=depth + 1)
            for k, v in value.items()
        }
    if isinstance(value, (list, tuple)):
        return [
            _sanitize_json_value(item, home=home, max_chars=max_chars, depth=depth + 1)
            for item in value
        ]
    return value


def log_hook(
    component: str,
    level: str,
    message: str,
    ctx: RuntimeContext,
    *,
    max_bytes: int = LOG_MAX_BYTES,
    backup_count: int = LOG_BACKUP_COUNT,
) -> None:
    """Append a privacy-stripped UTC Z log line to `<logs_root>/<component>.log` (5 MB x 5 rotation).

    Fail-safe: swallows OSError so a broken log path never breaks a hook.
    Format: `[YYYY-MM-DDTHH:MM:SSZ] [<component>] [<level>] <msg>` (UTF-8 LF).
    """
    safe_comp = sanitize_token(component, default="hook")
    lvl = level.strip().lower() if isinstance(level, str) else "info"
    if lvl not in _VALID_LOG_LEVELS:
        lvl = "info"
    clean_msg = sanitize_for_log(str(message), home=ctx.home)
    line = f"[{_utc_now()}] [{safe_comp}] [{lvl}] {clean_msg}\n".encode("utf-8")

    try:
        ctx.logs_root.mkdir(parents=True, exist_ok=True)
        log_path = ctx.logs_root / f"{safe_comp}.log"
        _rotate_log_file(log_path, max_bytes, backup_count)
        with open(log_path, "ab") as handle:
            handle.write(line)
    except OSError:
        pass


def emit_telemetry(
    events: list[dict[str, Any]],
    ctx: RuntimeContext,
    *,
    duration_ms: int | None = None,
) -> None:
    """Atomically append privacy-stripped telemetry records to `<session_dir>/events.jsonl`.

    Adds a UTC Z `t` timestamp to any record missing one, sanitizes string fields
    for PII/home-path/secret safety, and attaches integer `durationMs` when
    `duration_ms` or `ctx.dispatch_start_ns` is available. Swallows OSError
    after recording a warning in `hook-dispatch.log`.
    """
    if not events or ctx.session_dir is None:
        return

    now = _utc_now()
    computed_ms: int | None = None
    if duration_ms is not None:
        computed_ms = max(0, int(duration_ms))
    elif ctx.dispatch_start_ns is not None:
        computed_ms = max(0, (time.monotonic_ns() - ctx.dispatch_start_ns) // 1_000_000)

    encoded_lines: list[str] = []
    try:
        for ev in events:
            record = dict(ev)
            if "t" not in record or not record["t"]:
                record = {"t": now, **record}
            sanitized_record = _sanitize_json_value(
                record,
                home=ctx.home,
                max_chars=MAX_TELEMETRY_STR_CHARS,
            )
            if computed_ms is not None and "durationMs" not in sanitized_record:
                sanitized_record["durationMs"] = computed_ms
            encoded_lines.append(
                json.dumps(sanitized_record, separators=(",", ":"), ensure_ascii=False, allow_nan=False)
            )
        payload = ("\n".join(encoded_lines) + "\n").encode("utf-8")
    except (TypeError, ValueError) as exc:
        log_hook("hook-dispatch", "warn", f"telemetry serialization failed: {exc}", ctx)
        return

    try:
        ctx.session_dir.mkdir(parents=True, exist_ok=True)
        events_path = ctx.session_dir / "events.jsonl"
        with open(events_path, "ab") as handle:
            handle.write(payload)
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"telemetry write failed: {exc}", ctx)


def emit_compliance_log(
    *,
    ctx: RuntimeContext,
    event: str,
    native_event: str,
    hook_id: str,
    decision: str,
    mode: str,
    validation_outcome: str,
    exit_code: int,
    duration_ms: int,
    validation_steps: tuple[str, ...] | list[str] = (),
    error: str = "",
    intended_decision: str = "",
    max_bytes: int = LOG_MAX_BYTES,
    backup_count: int = LOG_BACKUP_COUNT,
) -> None:
    """Append one privacy-stripped RFC-0017 REQ-HEN-019 compliance record to `hook-compliance.jsonl`.

    Records structured metadata + wall-clock `durationMs` only — never raw
    commands, file contents, prompt bodies, emails, secrets, or home paths.
    Fail-safe: swallows OSError silently so a broken log path never breaks a hook.
    """
    clean_decision = sanitize_for_log(decision, home=ctx.home, max_chars=32)
    record: dict[str, Any] = {
        "schemaVersion": COMPLIANCE_SCHEMA_VERSION,
        "timestamp": _utc_now(),
        "harness": sanitize_for_log(ctx.harness, home=ctx.home, max_chars=64),
        "event": sanitize_for_log(event, home=ctx.home, max_chars=64),
        "nativeEvent": sanitize_for_log(native_event, home=ctx.home, max_chars=64),
        "hookId": sanitize_for_log(hook_id, home=ctx.home, max_chars=128),
        "decision": clean_decision,
        "mode": sanitize_for_log(mode, home=ctx.home, max_chars=32),
        "validationOutcome": sanitize_for_log(validation_outcome, home=ctx.home, max_chars=32),
        "exitCode": int(exit_code),
        "durationMs": max(0, int(duration_ms)),
    }
    if intended_decision:
        clean_intended = sanitize_for_log(intended_decision, home=ctx.home, max_chars=32)
        if clean_intended and clean_intended != clean_decision:
            record["intendedDecision"] = clean_intended
    if validation_steps:
        record["validationSteps"] = [
            sanitize_for_log(str(step), home=ctx.home, max_chars=64)
            for step in validation_steps
        ]
    if error:
        record["error"] = sanitize_for_log(error, home=ctx.home, max_chars=MAX_LOG_MESSAGE_CHARS)

    try:
        line = (
            json.dumps(record, separators=(",", ":"), ensure_ascii=False, allow_nan=False) + "\n"
        ).encode("utf-8")
        ctx.logs_root.mkdir(parents=True, exist_ok=True)
        comp_path = ctx.logs_root / COMPLIANCE_LOG_FILENAME
        _rotate_log_file(comp_path, max_bytes, backup_count)
        with open(comp_path, "ab") as handle:
            handle.write(line)
    except (OSError, TypeError, ValueError):
        pass


def _pending_context_dir(ctx: RuntimeContext, fallback_dir: Path | None) -> Path | None:
    return ctx.session_dir if ctx.session_dir is not None else fallback_dir


def enqueue_pending_context(
    text: str,
    ctx: RuntimeContext,
    fallback_dir: Path | None = None,
) -> None:
    """Append a pending context notice to `.pending-context.jsonl`."""
    if not text:
        return
    target_dir = _pending_context_dir(ctx, fallback_dir)
    if target_dir is None:
        return

    record = json.dumps({"t": _utc_now(), "text": text}, separators=(",", ":"), ensure_ascii=False)
    payload = (record + "\n").encode("utf-8")
    try:
        target_dir.mkdir(parents=True, exist_ok=True)
        queue_path = target_dir / ".pending-context.jsonl"
        with open(queue_path, "ab") as handle:
            handle.write(payload)
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"pending context enqueue failed: {exc}", ctx)


def drain_pending_context(
    ctx: RuntimeContext,
    fallback_dir: Path | None = None,
) -> list[str]:
    """Atomically rename, read, deduplicate (order-preserving), and unlink `.pending-context.jsonl`."""
    target_dir = _pending_context_dir(ctx, fallback_dir)
    if target_dir is None:
        return []

    queue_path = target_dir / ".pending-context.jsonl"
    drain_path = target_dir / f".pending-context.drain.{os.getpid()}.{time.time_ns()}.jsonl"

    try:
        os.replace(queue_path, drain_path)
    except FileNotFoundError:
        return []
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"pending context drain rename failed: {exc}", ctx)
        return []

    messages: list[str] = []
    seen: set[str] = set()
    try:
        raw_text = drain_path.read_text(encoding="utf-8", errors="replace")
        for raw_line in raw_text.splitlines():
            line = raw_line.strip()
            if not line:
                continue
            try:
                item = json.loads(line)
            except (json.JSONDecodeError, ValueError) as exc:
                log_hook("hook-dispatch", "warn", f"skipping corrupt pending context line: {exc}", ctx)
                continue
            text = item.get("text") if isinstance(item, dict) else None
            if isinstance(text, str) and text and text not in seen:
                seen.add(text)
                messages.append(text)
    except OSError as exc:
        log_hook("hook-dispatch", "warn", f"pending context drain read failed: {exc}", ctx)
    finally:
        try:
            os.unlink(drain_path)
        except OSError:
            pass

    return messages


def resolve_hook_mode(
    entry: Mapping[str, Any],
    harness: str,
    default: Mode = "observe",
) -> Mode:
    """Resolve effective hook mode (`enforce` | `observe`) for a manifest entry and harness."""
    mode_cfg = entry.get("mode")
    if isinstance(mode_cfg, str) and mode_cfg in ("enforce", "observe"):
        return mode_cfg  # type: ignore[return-value]
    if isinstance(mode_cfg, Mapping):
        per_harness = mode_cfg.get(harness)
        if isinstance(per_harness, str) and per_harness in ("enforce", "observe"):
            return per_harness  # type: ignore[return-value]
        fallback = mode_cfg.get("default")
        if isinstance(fallback, str) and fallback in ("enforce", "observe"):
            return fallback  # type: ignore[return-value]
    return default
