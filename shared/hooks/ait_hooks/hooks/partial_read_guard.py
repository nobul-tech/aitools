"""ait_hooks.hooks.partial_read_guard -- observe-mode partial-read detector and tracker.

Intent:
    Purpose: Catch truncated file reads on mandatory full-read governance and
    mission-brief files across Antigravity, Cursor, Grok TUI, and Gemini CLI,
    track uncontinued partial reads per session in hardened temp state
    (`ait_hooks.state`, subdir `partial-reads/`), clear tracked entries once a
    follow-up read reaches EOF, and emit crisp observe-mode continuation and
    uncontinued-read notices (queued via `.pending-context.jsonl` ->
    `PreInvocation` on Antigravity) without ever blocking a tool call.
    Scope: Two-tier truncation detection (Tier 1 `event.tool_response` inspection
    + Tier 2 deterministic disk calculation against the 800-line / 46,080-byte
    read cap), symlink-aware path resolution via `ait_hooks.lib.path_walk`,
    `#270` mandatory full-read scope filtering, intentional slice & binary file
    exclusions, stateful per-session uncontinued tracking, and `hook_warn`
    telemetry (`src: "prg"`). NOT harness wire formatting (`adapters/`) or
    manifest dispatch (`registry.py`).
    Audience: Commander Jose, `ait_hooks.registry`, `dispatch.py`, guard tests,
    and code/doc reviewers.

How This Hook Works (Plain-English Guide for Mere Mortals)
==========================================================

1. What problem this solves
---------------------------
When an AI assistant reads a long instruction file (such as a skill's
`SKILL.md`, a project rule under `.claude/rules/`, or a mission brief), the
editor or harness often hands back only the first chunk — for example, the
first 800 lines or the first 46,080 bytes — and cuts off the rest.

If the assistant forgets to ask for the rest of the file, it silently works
with half the instructions and makes avoidable mistakes. This hook watches
file reads after they happen (`PostToolUse`) and taps the assistant on the
shoulder whenever a must-read-in-full file was cut off.

2. Why Antigravity works differently from Cursor, Grok TUI, and Gemini CLI
--------------------------------------------------------------------------
Harnesses differ in what they hand to a `PostToolUse` hook, so this guard uses
a two-tier check:

- **Tier 1 — Harnesses that show us the tool output (Cursor, Grok TUI, Gemini CLI):**
  When the harness sends `tool_response` / `tool_output` in the hook input, we
  inspect that text directly for truncation signals:
  * Byte-cap cutoffs (`Partial read ... truncated at the 46080-byte limit`,
    extracting `ByteOffset=...` when present — while recognizing that a final
    chunk like `Showing bytes 46080-53385 of 53385` without `truncated at` has
    actually reached the end of the file).
  * Line-cap cutoffs (`Showing lines 1-800 of 1200`, which has NO `"Partial read"`
    phrase at all!).
  * Generic truncation markers (`[... N more lines]`, `Output truncated`, etc.).

- **Tier 2 — Antigravity (where `PostToolUse` hides the tool output):**
  Antigravity tells `PostToolUse` *which* file was read and *which* range was
  requested (`Path`, `StartLine`, `EndLine`, `ByteOffset`), but omits the text
  returned to the model. So when `event.tool_response` is empty, we resolve the
  real file path safely (anchored strictly to `event.cwd`, never `os.getcwd()`,
  with a 40-hop symlink cycle guard via `ait_hooks.lib.path_walk`), stream the
  requested range directly from disk, and compare it against Antigravity's
  `800 lines / 46,080 bytes` per-call ceiling. If the file keeps going past
  that ceiling, we know for certain the read was cut off — and we compute the
  exact `ByteOffset=...` or `StartLine=...` needed for the next call.

3. How it avoids nagging on ordinary files, binary files, or intentional slices
-------------------------------------------------------------------------------
- **Mandatory files only (`#270`):** Ordinary source code, tests, and
  background orientation docs never trigger truncation warnings on their own.
  The hook only watches files an assistant must read completely:
  * Always-full governance/brief files: `SKILL.md`, `CLAUDE.md`, `AGENTS.md`,
    `GEMINI.md`, `*-brief.md`, and `*.md` rules under `.claude/rules/`,
    `shared/rules/`, `.agents/rules/`, or `shared/antigravity/rules/` (skipping
    `*.bak.*` and `*.tmpmv` backups).
  * Session-specific mandatory files: any file explicitly marked `read in full`
    or `read as system instructions` inside an active `*-brief.md` in the
    session scratch directory OR any `*-brief.md` already read during the
    session (for example, a delegate reading its brief from a parent's scratch
    directory; excluding `develop understanding...` and `read frontmatter only`
    items, capped at 5 briefs / 128 KB each).
- **Intentional slices are respected:** If the assistant asked for a specific
  small window with both `StartLine` and `EndLine` set and that slice fits
  within `800 lines` and `46,080 bytes`, the read was deliberate — not an
  accidental cutoff — so the hook stays silent. (If that slice happens to reach
  the end of the file, it also clears any earlier pending cutoff on that file.)
- **Binary and media files are skipped:** Images, PDFs, Office docs, audio,
  video, archives, compiled binaries, and any file containing a NUL (`\\x00`)
  byte in its first 512 bytes use page/frame windows rather than text caps and
  are always skipped.

4. How it remembers and clears continued reads (the per-session notepad)
------------------------------------------------------------------------
For each session, the hook maintains a tiny private JSON file under the
hardened temp state directory (`partial-reads/<session_id>.json`, mode `0600`,
owned by the current user, auto-pruned after 7 days):

- **When a mandatory file `X` is cut off:** The hook writes `X` and its exact
  next `ByteOffset` or `StartLine` onto the notepad, logs `hook_warn` telemetry
  (`src: "prg"`, `uncontinued: 0`), and emits one short continuation hint.
- **When a follow-up read reads a middle chunk of `X`:** The notepad updates
  with the new next offset/line and stays helpful without scolding.
- **When a follow-up read reaches the end of `X`:** The hook crosses `X` off
  the notepad and returns completely silent (no message, no telemetry).
- **When the assistant moves on to a different file `Y` while `X` is unfinished:**
  The hook spots `X` still sitting on the notepad, emits ONE crisp reminder
  naming the unfinished file `X` and how to resume it (`uncontinued: 1`), and
  marks `X` as already warned so later reads of files `Z`, `W`, ... never spam.
- If the temp state directory is unavailable or unsafe, the hook fails open
  gracefully and still works statelessly.

5. Why it never blocks (and why Claude Code is excluded)
--------------------------------------------------------
- **Strictly observe-only:** `evaluate()` ALWAYS returns `action="allow"` and
  `mode="observe"`, even if `config["mode"]` is set to `"enforce"`. It advises;
  it never interrupts a workflow.
- **Delivery across harnesses:** Cursor, Grok TUI, and Gemini CLI receive the
  notice directly on `PostToolUse` / `AfterTool`. Because Antigravity's
  `PostToolUse` cannot inject context directly, `AntigravityAdapter` queues the
  notice into `.pending-context.jsonl` and delivers it cleanly at the very next
  `PreInvocation` — right before the assistant picks its next tool call.
- **Why Claude Code is not in `hooks-manifest.json`:** Claude Code's adapter
  strictly limits `PostToolUse` to `Write|Edit` (Review Focus #6) so ordinary
  `Read` calls pay zero Python startup overhead. Excluding `claude-code` in the
  manifest preserves that fast-path invariant intact.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import re
import stat
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.lib.path_walk import resolve_safe_path
from ait_hooks.runtime import RuntimeContext
from ait_hooks.state import (
    ensure_state_dir,
    prune_old_files,
    sanitize_token,
    state_dir_path,
    state_is_safe,
    write_atomic,
)

HOOK_ID = "partial-read-guard"
STATE_SUBDIR = "partial-reads"
DEFAULT_MAX_LINES = 800
DEFAULT_MAX_BYTES = 46_080
PRUNE_MAX_AGE_DAYS = 7
BINARY_PEEK_BYTES = 512
MAX_BRIEF_FILES = 5
MAX_BRIEF_READ_BYTES = 131_072  # 128 KB cap per mission brief
MAX_LINE_COUNT_BYTES = 2 * 1024 * 1024  # 2 MB ceiling for full-file line tallying

BINARY_EXTENSIONS: frozenset[str] = frozenset(
    {
        ".png",
        ".jpg",
        ".jpeg",
        ".webp",
        ".heic",
        ".heif",
        ".gif",
        ".pdf",
        ".docx",
        ".doc",
        ".pptx",
        ".ppt",
        ".odt",
        ".odp",
        ".xlsx",
        ".xls",
        ".ods",
        ".mp3",
        ".wav",
        ".m4a",
        ".aac",
        ".ogg",
        ".opus",
        ".flac",
        ".mp4",
        ".webm",
        ".mov",
        ".zip",
        ".gz",
        ".tar",
        ".tgz",
        ".bz2",
        ".xz",
        ".7z",
        ".db",
        ".sqlite",
        ".sqlite3",
        ".wasm",
        ".pyc",
        ".so",
        ".dylib",
        ".dll",
        ".exe",
        ".bin",
        ".ttf",
        ".otf",
        ".woff",
        ".woff2",
    }
)

_ALWAYS_FULL_BASENAMES: frozenset[str] = frozenset(
    {
        "skill.md",
        "claude.md",
        "agents.md",
        "gemini.md",
    }
)
_RULE_DIR_PREFIXES: tuple[str, ...] = (
    ".claude/rules/",
    "shared/rules/",
    ".agents/rules/",
    "shared/antigravity/rules/",
)

# Tier 1 response patterns (anchored to structured truncation headers/markers so prose
# mentioning "Partial read" inside rules like aitools-bootstrap.md never false-positives).
_PARTIAL_READ_STRUCTURED_RE = re.compile(
    r"\bPartial read\s*(?:\(lines\s+\d+\s*-\s*\d+\s+of\s+\d+\)|[:(][^\n]{0,80}\btruncat)",
    re.IGNORECASE,
)
_BYTE_LIMIT_TRUNC_RE = re.compile(
    r"truncated at the\s+(\d+)-byte limit",
    re.IGNORECASE,
)
_SHOWING_BYTES_RE = re.compile(
    r"Showing bytes\s+(\d+)\s*-\s*(\d+)\s+of\s+(\d+)",
    re.IGNORECASE,
)
_BYTE_OFFSET_HINT_RE = re.compile(r"\bByteOffset\s*=\s*(\d+)")
_SHOWING_LINES_RE = re.compile(
    r"Showing lines\s+(\d+)\s*-\s*(\d+)\s+of\s+(\d+)",
    re.IGNORECASE,
)
_LINES_OF_RE = re.compile(
    r"(?:^|[\n(\[\"{:])\s*lines\s+(\d+)\s*-\s*(\d+)\s+of\s+(\d+)\b",
    re.IGNORECASE,
)
_GENERIC_TRUNC_RES: tuple[re.Pattern[str], ...] = (
    re.compile(r"\[\.\.\.\s*\d+\s+more\s+lines\]", re.IGNORECASE),
    re.compile(r"\bOutput truncated\b", re.IGNORECASE),
    re.compile(
        r"\btruncated\b[^\n]{0,60}\b(?:limit|bytes|lines|chars|characters)\b",
        re.IGNORECASE,
    ),
    re.compile(
        r"\b\d+\s+more\s+lines\s+(?:not\s+shown|omitted|remaining)\b",
        re.IGNORECASE,
    ),
)

# Mission brief `## required-context` parsing patterns
_REQ_CONTEXT_HEADING_RE = re.compile(r"^##\s+required-context\b", re.IGNORECASE)
_ANY_H2_RE = re.compile(r"^##\s+")
_RC_PREFIX_RE = re.compile(
    r"^\s*(?:[-*]\s+)?(?:(?:[0-9a-f]{4}-)?RC\d{3}\s*:\s*|\d+\.\s+)",
    re.IGNORECASE,
)
_DASH_SPLIT_RE = re.compile(r"\s+(?:\u2014|\u2013|--|-)\s+")
_MANDATORY_FULL_READ_RE = re.compile(
    r"\bread\s+(?:in\s+full|as\s+system\s+instructions)\b",
    re.IGNORECASE,
)
_NON_FULL_READ_RE = re.compile(
    r"\b(?:develop\s+understanding|read\s+frontmatter\s+only)\b",
    re.IGNORECASE,
)
_BACKTICK_RE = re.compile(r"`([^`\n]+)`")
_BRACE_RE = re.compile(r"^(.*)\{([^{}]+)\}(.*)$")
_PATH_TOKEN_RE = re.compile(
    r"(?:~[/\\]|%USERPROFILE%[/\\]|[A-Za-z]:[/\\]|\.{1,2}[/\\]|/|[^\s\"'`()\[\],;:]+[/\\])"
    r"[^\s\"'`()\[\],;:]*|"
    r"\b[A-Za-z0-9_.-]+\.(?:md|py|sh|ps1|pl|json|ya?ml|toml|txt|ts|js)\b",
    re.IGNORECASE,
)
_SKIP_GLOB_TOKEN_RE = re.compile(r"^\*(?:\.[A-Za-z0-9_*.-]+)?$")
_USER_SCOPE_RE = re.compile(r"\buser-scope\b", re.IGNORECASE)
_USER_PROFILE_PREFIX_RE = re.compile(r"^%USERPROFILE%[/\\]", re.IGNORECASE)


@dataclass(frozen=True)
class _TruncationInfo:
    """Outcome of Tier 1 or Tier 2 truncation analysis for one file read."""

    truncated: bool
    reached_eof: bool
    kind: str = ""  # "byte_cap" | "line_cap" | "marker" | ""
    next_byte_offset: int | None = None
    next_start_line: int | None = None
    total_bytes: int | None = None
    total_lines: int | None = None


def _positive_int(config: Mapping[str, Any], key: str, default: int) -> int:
    val = config.get(key)
    if isinstance(val, int) and not isinstance(val, bool) and val > 0:
        return val
    return default


def _tmp_root_from_config(config: Mapping[str, Any]) -> Path | None:
    raw = config.get("tmp_root")
    if isinstance(raw, Path):
        return raw
    if isinstance(raw, str) and raw.strip():
        return Path(raw)
    return None


def _canon_key(path: Path) -> str:
    return os.path.normcase(path.as_posix())


def _is_backup_name(name_lower: str) -> bool:
    return ".bak." in name_lower or name_lower.endswith(".tmpmv")


def _is_always_mandatory_path(resolved: Path) -> bool:
    """Return True if `resolved` is a harness governance or mission-brief file."""
    name_lower = resolved.name.lower()
    if not name_lower or _is_backup_name(name_lower):
        return False
    if name_lower in _ALWAYS_FULL_BASENAMES or name_lower.endswith("-brief.md"):
        return True
    if not name_lower.endswith(".md"):
        return False
    posix_lower = resolved.as_posix().lower()
    for prefix in _RULE_DIR_PREFIXES:
        if posix_lower.startswith(prefix) or f"/{prefix}" in posix_lower:
            return True
    return False


def _expand_home_prefix(raw_path: str, home: Path) -> str:
    if raw_path.startswith("~/") or raw_path.startswith("~\\"):
        return str(home) + "/" + raw_path[2:]
    if _USER_PROFILE_PREFIX_RE.match(raw_path):
        return str(home) + "/" + raw_path[len("%USERPROFILE%/") :]
    return raw_path


def _expand_braces(path_expr: str, *, limit: int = 20) -> list[str]:
    m = _BRACE_RE.match(path_expr)
    if m is None:
        return [path_expr]
    prefix, inner, suffix = m.group(1), m.group(2), m.group(3)
    parts = [p.strip() for p in inner.split(",") if p.strip()]
    if not parts:
        return [path_expr]
    return [f"{prefix}{p}{suffix}" for p in parts[:limit]]


def _extract_rc_path_tokens(item_part: str, instr_part: str) -> list[str]:
    raw_tokens: list[str] = []
    seen: set[str] = set()

    def _add(tok: str) -> None:
        cleaned = tok.strip().strip("`'\"()[]<>,;:")
        if not cleaned or _SKIP_GLOB_TOKEN_RE.match(cleaned):
            return
        for expanded in _expand_braces(cleaned):
            if expanded not in seen:
                seen.add(expanded)
                raw_tokens.append(expanded)

    for span in _BACKTICK_RE.findall(item_part):
        if _PATH_TOKEN_RE.search(span):
            _add(span)
    for span in _BACKTICK_RE.findall(instr_part):
        if not _SKIP_GLOB_TOKEN_RE.match(span.strip()) and (
            "/" in span or "\\" in span or span.strip().lower().endswith(".md")
        ):
            _add(span)

    without_bt = _BACKTICK_RE.sub(" ", item_part)
    for m in _PATH_TOKEN_RE.finditer(without_bt):
        _add(m.group(0))
    return raw_tokens


def _resolve_brief_token(
    raw_ref: str,
    *,
    home: Path,
    bases: tuple[str, ...],
) -> Path | None:
    cleaned = raw_ref.strip().strip("`'\"()[]<>,;:")
    if not cleaned or "<" in cleaned or ">" in cleaned:
        return None
    expanded = _expand_home_prefix(cleaned, home)
    for base in bases:
        resolved = resolve_safe_path(expanded, base, must_exist=True)
        if resolved is not None:
            return resolved
    # Fallback to synthetic path normalization (e.g. Tier 1 unit tests without files on disk)
    for base in bases:
        resolved = resolve_safe_path(expanded, base, must_exist=False)
        if resolved is not None:
            return resolved
    return None


def _collect_brief_files(
    ctx: RuntimeContext,
    extra_briefs: list[str],
    event_cwd: str,
) -> list[Path]:
    """Return up to `MAX_BRIEF_FILES` existing regular `*-brief.md` paths safely."""
    found: list[Path] = []
    seen_keys: set[str] = set()

    def _add_candidate(raw_path: str, base_cwd: str) -> None:
        if len(found) >= MAX_BRIEF_FILES:
            return
        resolved = resolve_safe_path(raw_path, base_cwd, must_exist=True)
        if resolved is None:
            return
        if not resolved.name.lower().endswith("-brief.md"):
            return
        try:
            st = os.stat(resolved)
        except OSError:
            return
        if not stat.S_ISREG(st.st_mode):
            return
        key = _canon_key(resolved)
        if key not in seen_keys:
            seen_keys.add(key)
            found.append(resolved)

    if ctx.session_dir is not None:
        try:
            if ctx.session_dir.is_dir() and not ctx.session_dir.is_symlink():
                entries = sorted(ctx.session_dir.iterdir(), key=lambda p: p.name)
                for entry in entries:
                    if len(found) >= MAX_BRIEF_FILES:
                        break
                    if entry.name.lower().endswith("-brief.md"):
                        _add_candidate(entry.name, str(ctx.session_dir))
        except OSError:
            pass

    for raw_brief in extra_briefs:
        if len(found) >= MAX_BRIEF_FILES:
            break
        if isinstance(raw_brief, str) and raw_brief:
            _add_candidate(raw_brief, event_cwd)

    return found


def _matches_active_brief_mandatory(
    target: Path,
    *,
    ctx: RuntimeContext,
    event_cwd: str,
    extra_briefs: list[str],
) -> bool:
    """Return True if `target` is listed as `read in full`/`read as system instructions` in a brief."""
    brief_paths = _collect_brief_files(ctx, extra_briefs, event_cwd)
    if not brief_paths:
        return False

    target_key = _canon_key(target)
    target_name_lower = target.name.lower()
    if _is_backup_name(target_name_lower):
        return False

    base_list: list[str] = []
    if ctx.project_root is not None:
        base_list.append(str(ctx.project_root))
    if event_cwd and event_cwd not in base_list:
        base_list.append(event_cwd)
    base_list.append("")
    bases = tuple(base_list)

    for brief_path in brief_paths:
        try:
            with open(brief_path, "rb") as fh:
                brief_text = fh.read(MAX_BRIEF_READ_BYTES).decode("utf-8", errors="replace")
        except OSError:
            continue

        in_rc = False
        for line in brief_text.splitlines():
            if _REQ_CONTEXT_HEADING_RE.match(line):
                in_rc = True
                continue
            if in_rc and _ANY_H2_RE.match(line):
                break
            if not in_rc or not line.strip():
                continue

            stripped = _RC_PREFIX_RE.sub("", line).strip()
            dash_matches = list(_DASH_SPLIT_RE.finditer(stripped))
            if not dash_matches:
                continue
            last_dash = dash_matches[-1]
            item_part = stripped[: last_dash.start()].strip()
            instr_part = stripped[last_dash.end() :].strip()

            if _NON_FULL_READ_RE.search(instr_part) is not None:
                continue
            if _MANDATORY_FULL_READ_RE.search(instr_part) is None:
                continue

            is_user_scope = _USER_SCOPE_RE.search(item_part) is not None
            for tok in _extract_rc_path_tokens(item_part, instr_part):
                if is_user_scope and "/" not in tok and "\\" not in tok and not tok.startswith("~"):
                    low = tok.lower()
                    if low == "claude.md":
                        tok = "~/.claude/CLAUDE.md"
                    elif low == "gemini.md":
                        tok = "~/.gemini/GEMINI.md"
                    elif low == "agents.md":
                        tok = "~/.gemini/config/AGENTS.md"
                    else:
                        continue

                only_md = False
                is_dir_spec = False
                target_str = tok
                if target_str.endswith("/*.md") or target_str.endswith("\\*.md"):
                    target_str = target_str[:-5]
                    only_md = True
                    is_dir_spec = True
                elif target_str.endswith("/*") or target_str.endswith("\\*"):
                    target_str = target_str[:-2]
                    is_dir_spec = True
                elif target_str.endswith("/") or target_str.endswith("\\"):
                    only_md = True
                    is_dir_spec = True

                cand = _resolve_brief_token(target_str, home=ctx.home, bases=bases)
                if cand is None:
                    continue

                cand_key = _canon_key(cand)
                if not is_dir_spec:
                    if cand_key == target_key:
                        return True
                    try:
                        if cand.is_dir():
                            is_dir_spec = True
                    except OSError:
                        pass

                if is_dir_spec:
                    if only_md and not target_name_lower.endswith(".md"):
                        continue
                    prefix = cand_key.rstrip("/") + "/"
                    if target_key.startswith(prefix):
                        return True

    return False


def _is_mandatory_file(
    target: Path,
    *,
    ctx: RuntimeContext,
    event_cwd: str,
    extra_briefs: list[str],
) -> bool:
    if _is_always_mandatory_path(target):
        return True
    return _matches_active_brief_mandatory(
        target,
        ctx=ctx,
        event_cwd=event_cwd,
        extra_briefs=extra_briefs,
    )


def _count_disk_lines_bounded(path: Path) -> int | None:
    """Return exact line count if `path` is an existing regular file <= 2 MB, else None."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_LINE_COUNT_BYTES:
        return None
    try:
        count = 0
        with open(path, "rb") as fh:
            for _ in fh:
                count += 1
        return count
    except OSError:
        return None


def _detect_tier1(
    tool_response: str,
    read_range: Mapping[str, int],
    *,
    resolved: Path,
    max_bytes: int,
    extra_markers: list[str],
) -> _TruncationInfo:
    """Inspect explicit `event.tool_response` for byte-cap, line-cap, or generic cutoffs."""
    rr = read_range if isinstance(read_range, Mapping) else {}
    has_targeted_slice = "start_line" in rr and "end_line" in rr

    m_bytes = _SHOWING_BYTES_RE.search(tool_response)
    m_byte_limit = _BYTE_LIMIT_TRUNC_RE.search(tool_response)
    m_byte_offset = _BYTE_OFFSET_HINT_RE.search(tool_response)
    m_lines = _SHOWING_LINES_RE.search(tool_response) or _LINES_OF_RE.search(tool_response)
    has_partial_read = _PARTIAL_READ_STRUCTURED_RE.search(tool_response) is not None

    b_end: int | None = int(m_bytes.group(2)) if m_bytes else None
    b_total: int | None = int(m_bytes.group(3)) if m_bytes else None
    l_end: int | None = int(m_lines.group(2)) if m_lines else None
    l_total: int | None = int(m_lines.group(3)) if m_lines else None

    # 1. Byte-cap detection (carefully handling final ByteOffset chunks whose header still
    #    starts with "Partial read" while showing bytes N-Total of Total without "truncated at").
    bytes_reached_end = m_bytes is not None and b_end is not None and b_total is not None and b_end >= b_total
    is_byte_trunc = (
        m_byte_limit is not None
        or (m_bytes is not None and b_end is not None and b_total is not None and b_end < b_total)
        or (has_partial_read and not bytes_reached_end)
    )
    if is_byte_trunc:
        if m_byte_offset is not None:
            next_bo = int(m_byte_offset.group(1))
        elif b_end is not None and b_total is not None and b_end < b_total:
            next_bo = b_end
        else:
            next_bo = max(0, rr.get("byte_offset", 0)) + max_bytes
        return _TruncationInfo(
            truncated=True,
            reached_eof=False,
            kind="byte_cap",
            next_byte_offset=next_bo,
            total_bytes=b_total,
            total_lines=l_total,
        )

    # 2. Line-cap detection ("Showing lines 1-800 of 1200" -- has NO "Partial read" substring!)
    if m_lines is not None and l_end is not None and l_total is not None:
        if l_end < l_total:
            if has_targeted_slice and l_end >= rr["end_line"]:
                return _TruncationInfo(
                    truncated=False,
                    reached_eof=False,
                    total_bytes=b_total,
                    total_lines=l_total,
                )
            return _TruncationInfo(
                truncated=True,
                reached_eof=False,
                kind="line_cap",
                next_start_line=l_end + 1,
                total_bytes=b_total,
                total_lines=l_total,
            )
        return _TruncationInfo(
            truncated=False,
            reached_eof=True,
            total_bytes=b_total,
            total_lines=l_total,
        )

    if bytes_reached_end:
        return _TruncationInfo(
            truncated=False,
            reached_eof=True,
            total_bytes=b_total,
            total_lines=l_total,
        )

    # 3. Generic truncation markers
    for pat in _GENERIC_TRUNC_RES:
        if pat.search(tool_response) is not None:
            return _TruncationInfo(truncated=True, reached_eof=False, kind="marker")
    for lit in extra_markers:
        if lit and lit in tool_response:
            return _TruncationInfo(truncated=True, reached_eof=False, kind="marker")

    # 4. Clean non-truncated response
    if has_targeted_slice:
        disk_lines = _count_disk_lines_bounded(resolved)
        reached = disk_lines is not None and rr["end_line"] >= disk_lines
        return _TruncationInfo(truncated=False, reached_eof=reached, total_lines=disk_lines)
    return _TruncationInfo(truncated=False, reached_eof=True)


def _detect_tier2_disk(
    resolved: Path,
    read_range: Mapping[str, int],
    *,
    max_lines: int,
    max_bytes: int,
) -> _TruncationInfo | None:
    """Deterministically check whether reading `resolved` with `read_range` hits the cap.

    Returns `None` when the file is missing, non-regular, unreadable, or binary (contains NUL).
    Streams line-by-line so large files are never loaded into memory.
    """
    try:
        st = os.stat(resolved)
    except OSError:
        return None
    if not stat.S_ISREG(st.st_mode):
        return None

    rr = read_range if isinstance(read_range, Mapping) else {}
    start_line = max(1, rr.get("start_line", 1))
    has_end = "end_line" in rr
    end_line = rr["end_line"] if has_end else None
    byte_offset = max(0, rr.get("byte_offset", 0))

    try:
        with open(resolved, "rb") as fh:
            peek = fh.read(BINARY_PEEK_BYTES)
            if b"\x00" in peek:
                return None
            file_size = os.fstat(fh.fileno()).st_size
            if file_size == 0:
                return _TruncationInfo(
                    truncated=False,
                    reached_eof=True,
                    total_bytes=0,
                    total_lines=0,
                )
            if has_end and end_line is not None and end_line < start_line:
                return _TruncationInfo(
                    truncated=False,
                    reached_eof=False,
                    total_bytes=file_size,
                )

            fh.seek(0)
            count_full_lines = file_size <= MAX_LINE_COUNT_BYTES
            total_lines = 0
            range_lines = 0
            window_bytes = 0
            has_more_after_end = False
            trunc_kind = ""
            next_bo: int | None = None
            next_sl: int | None = None
            counted_all = True

            for lineno, raw_line in enumerate(fh, 1):
                total_lines = lineno
                if lineno < start_line:
                    continue
                if has_end and end_line is not None and lineno > end_line:
                    has_more_after_end = True
                    if not count_full_lines:
                        counted_all = False
                        break
                    continue

                range_lines += 1
                if range_lines <= max_lines:
                    window_bytes += len(raw_line)
                    if not trunc_kind and (window_bytes - byte_offset) > max_bytes:
                        trunc_kind = "byte_cap"
                        next_bo = byte_offset + max_bytes
                        if not count_full_lines:
                            counted_all = False
                            break
                else:
                    if not trunc_kind:
                        trunc_kind = "line_cap"
                        next_sl = start_line + max_lines
                        if not count_full_lines:
                            counted_all = False
                            break
    except OSError:
        return None

    final_total_lines = total_lines if counted_all else None
    if trunc_kind == "byte_cap":
        return _TruncationInfo(
            truncated=True,
            reached_eof=False,
            kind="byte_cap",
            next_byte_offset=next_bo,
            total_bytes=file_size,
            total_lines=final_total_lines,
        )
    if trunc_kind == "line_cap":
        return _TruncationInfo(
            truncated=True,
            reached_eof=False,
            kind="line_cap",
            next_start_line=next_sl,
            total_bytes=file_size,
            total_lines=final_total_lines,
        )
    return _TruncationInfo(
        truncated=False,
        reached_eof=not has_more_after_end,
        total_bytes=file_size,
        total_lines=final_total_lines,
    )


def _lstat_exists(path: Path) -> bool:
    try:
        os.lstat(path)
        return True
    except OSError:
        return False


def _load_session_state(
    safe_sid: str,
    tmp_root: Path | None,
) -> tuple[dict[str, dict[str, Any]], list[str], list[str], bool]:
    """Load `(pending, briefs, warnings, state_available)` without creating dirs."""
    if not safe_sid:
        return {}, [], [], False

    state_dir = state_dir_path(STATE_SUBDIR, tmp_root=tmp_root)
    if not _lstat_exists(state_dir.parent) and not _lstat_exists(state_dir):
        return {}, [], [], True

    if _lstat_exists(state_dir) and not state_is_safe(state_dir):
        return (
            {},
            [],
            [f"partial-read-guard: unsafe state directory {state_dir}; running statelessly"],
            False,
        )

    state_file = state_dir / f"{safe_sid}.json"
    try:
        st = os.lstat(state_file)
    except FileNotFoundError:
        return {}, [], [], True
    except OSError as exc:
        return {}, [], [f"partial-read-guard: cannot stat {state_file}: {exc}"], False

    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        return (
            {},
            [],
            [f"partial-read-guard: refusing non-regular state file {state_file}"],
            False,
        )

    try:
        parsed = json.loads(state_file.read_text(encoding="utf-8", errors="replace"))
    except (OSError, json.JSONDecodeError, ValueError):
        return {}, [], [], True

    if not isinstance(parsed, dict):
        return {}, [], [], True

    raw_pending = parsed.get("pending")
    pending: dict[str, dict[str, Any]] = {}
    if isinstance(raw_pending, dict):
        for k, v in raw_pending.items():
            if isinstance(k, str) and isinstance(v, dict):
                pending[k] = dict(v)

    raw_briefs = parsed.get("briefs")
    briefs: list[str] = (
        [b for b in raw_briefs if isinstance(b, str) and b][:MAX_BRIEF_FILES]
        if isinstance(raw_briefs, list)
        else []
    )
    return pending, briefs, [], True


def _save_session_state(
    safe_sid: str,
    tmp_root: Path | None,
    pending: dict[str, dict[str, Any]],
    briefs: list[str],
) -> list[str]:
    """Atomically persist session state and prune stale files (> 7 days). Fails open."""
    if not safe_sid:
        return []
    warnings: list[str] = []
    try:
        state_dir = ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
        state_file = state_dir / f"{safe_sid}.json"
        payload = json.dumps(
            {"pending": pending, "briefs": briefs[:MAX_BRIEF_FILES]},
            separators=(",", ":"),
            ensure_ascii=False,
        ) + "\n"
        write_atomic(state_file, payload)
        warnings.extend(
            prune_old_files(
                state_dir,
                max_age_days=PRUNE_MAX_AGE_DAYS,
                suffixes=(".json",),
            )
        )
    except (PermissionError, OSError) as exc:
        warnings.append(f"partial-read-guard: state save failed: {exc}")
    return warnings


def _format_truncation_notice(
    basename: str,
    trunc: _TruncationInfo,
    *,
    max_lines: int,
    max_bytes: int,
) -> str:
    if trunc.kind == "byte_cap" and trunc.next_byte_offset is not None:
        if trunc.total_bytes is not None:
            return (
                f"[partial-read-guard] {basename} was truncated at the {max_bytes:,}-byte limit "
                f"({trunc.next_byte_offset:,}/{trunc.total_bytes:,} B; mandatory full-read file). "
                f"Continue reading with ByteOffset={trunc.next_byte_offset} before acting."
            )
        return (
            f"[partial-read-guard] {basename} was truncated at the byte limit "
            f"(mandatory full-read file). Continue reading with ByteOffset={trunc.next_byte_offset} "
            "before acting."
        )
    if trunc.kind == "line_cap" and trunc.next_start_line is not None:
        shown_end = max(1, trunc.next_start_line - 1)
        if trunc.total_lines is not None:
            return (
                f"[partial-read-guard] {basename} was truncated at line {shown_end} of "
                f"{trunc.total_lines} (mandatory full-read file). Continue reading with "
                f"StartLine={trunc.next_start_line} before acting."
            )
        return (
            f"[partial-read-guard] {basename} was truncated at the {max_lines}-line limit "
            f"(mandatory full-read file). Continue reading with StartLine={trunc.next_start_line} "
            "before acting."
        )
    return (
        f"[partial-read-guard] {basename} was partially read (mandatory full-read file). "
        "Continue reading the remaining content to EOF before acting."
    )


def _format_uncontinued_notice(entry: Mapping[str, Any], current_basename: str) -> str:
    entry_base = str(entry.get("basename") or entry.get("file") or "mandatory file")
    next_bo = entry.get("next_byte_offset")
    next_sl = entry.get("next_start_line")
    if isinstance(next_bo, int) and not isinstance(next_bo, bool) and next_bo > 0:
        resume_hint = f"ByteOffset={next_bo}"
    elif isinstance(next_sl, int) and not isinstance(next_sl, bool) and next_sl > 0:
        resume_hint = f"StartLine={next_sl}"
    else:
        resume_hint = "to EOF"
    return (
        f"[partial-read-guard] Uncontinued partial read: {entry_base} was not finished "
        f"before reading {current_basename}. Resume {entry_base} ({resume_hint}) to read it in full."
    )


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Evaluate a PostToolUse(file_read) event in strict observe-only mode (never blocks)."""
    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}

    if event.event != "post_tool_use" or event.capability != "file_read":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")
    if event.tool_error or not event.file_path:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    has_response = bool(event.tool_response)
    resolved = resolve_safe_path(
        event.file_path,
        event.cwd,
        must_exist=not has_response,
    )
    if resolved is None:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    if resolved.suffix.lower() in BINARY_EXTENSIONS:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")

    max_lines = _positive_int(cfg, "max_lines", DEFAULT_MAX_LINES)
    max_bytes = _positive_int(cfg, "max_bytes", DEFAULT_MAX_BYTES)
    tmp_root = _tmp_root_from_config(cfg)
    raw_extra_markers = cfg.get("truncation_markers")
    extra_markers: list[str] = (
        [m for m in raw_extra_markers if isinstance(m, str) and m]
        if isinstance(raw_extra_markers, list)
        else []
    )

    canon_key = _canon_key(resolved)
    basename = resolved.name or event.file_path
    safe_sid = sanitize_token(event.session_id, default="")

    pending, briefs, log_lines, state_available = _load_session_state(safe_sid, tmp_root)
    state_dirty = False

    # Track any read mission brief in session state so its `read in full` list works
    # even when the brief lives in a parent session's scratch directory.
    if resolved.name.lower().endswith("-brief.md"):
        brief_str = str(resolved)
        if brief_str not in briefs:
            try:
                if resolved.is_file():
                    briefs = [brief_str, *briefs][:MAX_BRIEF_FILES]
                    state_dirty = True
            except OSError:
                pass

    notices: list[str] = []
    telemetry: list[dict[str, Any]] = []
    uncontinued_files: list[str] = []

    # Check if the assistant moved on to a different file while an earlier mandatory file
    # is still uncontinued (emit once per uncontinued file, then mark warned_uncontinued=True).
    for other_key, entry in pending.items():
        if other_key == canon_key:
            continue
        if entry.get("warned_uncontinued") is True:
            continue
        entry["warned_uncontinued"] = True
        state_dirty = True
        entry_base = str(entry.get("basename") or entry.get("file") or "file")
        entry_kind = str(entry.get("kind") or "unknown")
        uncontinued_files.append(entry_base)
        notices.append(_format_uncontinued_notice(entry, basename))
        telemetry.append(
            {
                "type": "hook_warn",
                "src": "prg",
                "d": {"file": entry_base, "kind": entry_kind, "uncontinued": 1},
            }
        )

    is_mandatory = (canon_key in pending) or _is_mandatory_file(
        resolved,
        ctx=ctx,
        event_cwd=event.cwd,
        extra_briefs=briefs,
    )

    truncated_now = False
    if is_mandatory:
        trunc: _TruncationInfo | None
        if has_response:
            trunc = _detect_tier1(
                event.tool_response,
                event.read_range,
                resolved=resolved,
                max_bytes=max_bytes,
                extra_markers=extra_markers,
            )
        else:
            trunc = _detect_tier2_disk(
                resolved,
                event.read_range,
                max_lines=max_lines,
                max_bytes=max_bytes,
            )

        if trunc is not None:
            if trunc.truncated:
                truncated_now = True
                pending[canon_key] = {
                    "file": str(resolved),
                    "basename": basename,
                    "kind": trunc.kind,
                    "next_byte_offset": trunc.next_byte_offset,
                    "next_start_line": trunc.next_start_line,
                    "total_bytes": trunc.total_bytes,
                    "total_lines": trunc.total_lines,
                    "warned_uncontinued": False,
                }
                state_dirty = True
                notices.append(
                    _format_truncation_notice(
                        basename,
                        trunc,
                        max_lines=max_lines,
                        max_bytes=max_bytes,
                    )
                )
                telemetry.append(
                    {
                        "type": "hook_warn",
                        "src": "prg",
                        "d": {"file": basename, "kind": trunc.kind, "uncontinued": 0},
                    }
                )
            elif trunc.reached_eof and canon_key in pending:
                pending.pop(canon_key, None)
                state_dirty = True

    if state_dirty and state_available and safe_sid:
        log_lines.extend(_save_session_state(safe_sid, tmp_root, pending, briefs))

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="observe",
        context="\n".join(notices),
        telemetry=telemetry,
        log_lines=log_lines,
        metadata={
            "truncated": truncated_now,
            "uncontinued": uncontinued_files,
        },
    )


__all__ = [
    "BINARY_EXTENSIONS",
    "DEFAULT_MAX_BYTES",
    "DEFAULT_MAX_LINES",
    "HOOK_ID",
    "STATE_SUBDIR",
    "evaluate",
]
