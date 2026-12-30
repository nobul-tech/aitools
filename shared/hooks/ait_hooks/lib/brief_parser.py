"""ait_hooks.lib.brief_parser -- shared mission-brief path locator and required-context parser.

Intent:
    Purpose: Provide one canonical mission-brief parser shared by
    `delegation_duty_guard` and `partial_read_guard` so both hooks locate
    referenced `*-brief.md` files (including paths containing spaces on macOS,
    Linux, and Windows) and parse `## required-context` entries identically
    without drifting on dash separators, instructions containing ` - ` or
    ` -- `, brace expansion, or home/repo path resolution.
    Scope: Home-prefix expansion, brace expansion, safe path resolution via
    `ait_hooks.lib.path_walk.resolve_safe_path`, mission-brief path locating,
    `## required-context` line iteration, instruction-aware dash splitting,
    path reference extraction, and directory-spec normalization. NOT brief
    budget accounting, duplicate rule checking, or truncation detection.
    Audience: `ait_hooks.hooks.delegation_duty_guard`,
    `ait_hooks.hooks.partial_read_guard`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import stat
from collections.abc import Iterator
from pathlib import Path

from ait_hooks.lib.path_walk import resolve_safe_path

_USER_PROFILE_PREFIX_RE = re.compile(r"^%USERPROFILE%[/\\]", re.IGNORECASE)

_BRIEF_QUOTED_RE = re.compile(
    r"""(?:`([^`\r\n]+-brief\.md)`|"([^"\r\n]+-brief\.md)"|'([^'\r\n]+-brief\.md)')""",
    re.IGNORECASE,
)
_BRIEF_REF_RE = re.compile(
    r"""(?:^|[\s"'`(<=:])([^\s"'`<>()\[\]]+-brief\.md)\b""",
    re.IGNORECASE,
)
_BRIEF_LINE_RE = re.compile(r"([^\r\n\"'`<>]+-brief\.md)\b", re.IGNORECASE)
_PATH_ROOT_ANCHOR_RE = re.compile(
    r"(?:^|(?<=[\s:=(\[]))(?:~[/\\]|%USERPROFILE%[/\\]|[A-Za-z]:[/\\]|\.{1,2}[/\\]|/)",
    re.IGNORECASE,
)

_REQ_CONTEXT_HEADING_RE = re.compile(r"^##\s+required-context\b", re.IGNORECASE)
_ANY_H2_RE = re.compile(r"^##\s+")
_RC_PREFIX_RE = re.compile(
    r"^\s*(?:[-*]\s+)?(?:(?:[0-9a-f]{4}-)?RC\d{3}\s*:\s*|\d+\.\s+)",
    re.IGNORECASE,
)
_DASH_SPLIT_RE = re.compile(r"\s+(?:\u2014|\u2013|--|-)\s+")
_EM_EN_DASH_CHARS = ("\u2014", "\u2013")

_KNOWN_RC_INSTR_START_RE = re.compile(
    r"^(?:read\s+(?:in\s+full|as\s+system\s+instructions|frontmatter\s+only)"
    r"|develop\s+understanding"
    r"|run\s+and\s+keep)\b",
    re.IGNORECASE,
)
_KNOWN_RC_INSTR_ANY_RE = re.compile(
    r"\b(?:read\s+(?:in\s+full|as\s+system\s+instructions|frontmatter\s+only)"
    r"|develop\s+understanding"
    r"|run\s+and\s+keep)\b",
    re.IGNORECASE,
)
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
_PATH_EXPR_RE = re.compile(
    r"(?:~[/\\]|%USERPROFILE%[/\\]|[A-Za-z]:[/\\]|\.{1,2}[/\\]|/|[^\s\"'`()\[\],;:]+[/\\])"
    r"[^\s\"'`()\[\],;:]*|"
    r"\b[A-Za-z0-9_.-]+\.(?:md|py|sh|ps1|pl|json|ya?ml|toml|txt|ts|js)\b",
    re.IGNORECASE,
)
_SPACED_SINGLE_PATH_RE = re.compile(
    r"^(?:~[/\\]|%USERPROFILE%[/\\]|[A-Za-z]:[/\\]|\.{1,2}[/\\]|/|[^,;:]+[/\\])"
    r"[^,;:]*(?:[/\\]|\.(?:md|py|sh|ps1|pl|json|ya?ml|toml|txt|ts|js))$",
    re.IGNORECASE,
)
_SKIP_GLOB_RE = re.compile(r"^\*(?:\.[A-Za-z0-9_*.-]+)?$")
_USER_SCOPE_RE = re.compile(r"\buser-scope\b", re.IGNORECASE)


def expand_home_prefix(raw_path: str, home: Path) -> str:
    """Expand leading `~/`, `~\\`, or `%USERPROFILE%\\` against explicit `home`."""
    if raw_path.startswith("~/") or raw_path.startswith("~\\"):
        return str(home) + "/" + raw_path[2:]
    if _USER_PROFILE_PREFIX_RE.match(raw_path):
        return str(home) + "/" + raw_path[len("%USERPROFILE%/") :]
    return raw_path


def expand_braces(path_expr: str, *, limit: int = 20) -> list[str]:
    """Expand a single `{a,b}` brace group into at most `limit` path strings."""
    match = _BRACE_RE.match(path_expr)
    if match is None:
        return [path_expr]
    prefix, inner, suffix = match.group(1), match.group(2), match.group(3)
    parts = [part.strip() for part in inner.split(",") if part.strip()]
    if not parts:
        return [path_expr]
    return [f"{prefix}{part}{suffix}" for part in parts[:limit]]


def resolve_brief_path(
    raw_path: str,
    *,
    home: Path,
    bases: tuple[Path | str | None, ...],
    must_exist: bool = True,
    fallback_synthetic: bool = False,
) -> Path | None:
    """Resolve `raw_path` safely via `resolve_safe_path` against ordered base dirs."""
    cleaned = raw_path.strip().strip("`'\"()[]<>,;:")
    if not cleaned or "<" in cleaned or ">" in cleaned:
        return None
    expanded = expand_home_prefix(cleaned, home)

    base_strs: list[str] = []
    seen_empty = False
    for base in bases:
        base_str = str(base) if base is not None else ""
        if not base_str:
            if seen_empty:
                continue
            seen_empty = True
        base_strs.append(base_str)

    for base_str in base_strs:
        resolved = resolve_safe_path(expanded, base_str, must_exist=must_exist)
        if resolved is not None:
            return resolved

    if must_exist and fallback_synthetic:
        for base_str in base_strs:
            resolved = resolve_safe_path(expanded, base_str, must_exist=False)
            if resolved is not None:
                return resolved

    return None


def locate_mission_brief(
    text: str,
    *,
    home: Path,
    cwd: Path | None,
    project_root: Path | None,
) -> Path | None:
    """Extract and safely resolve the referenced `*-brief.md` path from `text`.

    Tries quoted/backticked spans, unquoted path references, and line-based
    fallbacks (including `: ` splits and path-root anchors) so paths containing
    spaces resolve cleanly whenever a regular file exists at the target path.
    """
    if "-brief.md" not in text.lower():
        return None

    candidates: list[str] = []
    seen: set[str] = set()

    def _add_candidate(raw_cand: str) -> None:
        cleaned = raw_cand.strip().strip("`'\"()[]<>,;:")
        if cleaned and cleaned not in seen:
            seen.add(cleaned)
            candidates.append(cleaned)

    # 1. Backticked or quoted brief paths (preserves spaces verbatim)
    for match in _BRIEF_QUOTED_RE.finditer(text):
        for grp in match.groups():
            if grp:
                _add_candidate(grp)
                break
        if len(candidates) >= 12:
            break

    # 2. Unquoted non-whitespace brief references
    ref_count = 0
    for match in _BRIEF_REF_RE.finditer(text):
        _add_candidate(match.group(1))
        ref_count += 1
        if ref_count >= 10:
            break

    # 3. Line-based fallback for paths containing spaces (never shadowed by non-resolving refs)
    line_hits = 0
    for line in text.splitlines():
        if "-brief.md" not in line.lower():
            continue
        for m in _BRIEF_LINE_RE.finditer(line.strip()):
            span = m.group(1).strip()
            _add_candidate(span)
            if ": " in span:
                _add_candidate(span.rsplit(": ", 1)[-1])
            for anchor in _PATH_ROOT_ANCHOR_RE.finditer(span):
                _add_candidate(span[anchor.start() :])
            line_hits += 1
            if line_hits >= 10:
                break
        if line_hits >= 10:
            break

    bases: tuple[Path | str | None, ...] = (cwd, project_root, None)
    for raw_cand in candidates:
        resolved = resolve_brief_path(raw_cand, home=home, bases=bases, must_exist=True)
        if resolved is None:
            continue
        try:
            st = os.stat(resolved)
        except OSError:
            continue
        if stat.S_ISREG(st.st_mode):
            return resolved
    return None


def iter_required_context_lines(brief_text: str) -> Iterator[str]:
    """Yield non-empty lines inside a brief's `## required-context` section."""
    in_rc = False
    for line in brief_text.splitlines():
        if _REQ_CONTEXT_HEADING_RE.match(line):
            in_rc = True
            continue
        if in_rc and _ANY_H2_RE.match(line):
            break
        if in_rc and line.strip():
            yield line


def split_rc_line(line: str) -> tuple[str, str] | None:
    """Split one `## required-context` line into `(item_part, instr_part)`.

    Selects the separator dash using instruction-aware priority so spaced
    hyphens or double-dashes inside the instruction (such as
    `spec.md — read in full (sections 1 - 3)` or
    `spec.md — read in full -- focus on edge cases`) never truncate the
    instruction text.
    """
    stripped = _RC_PREFIX_RE.sub("", line).strip()
    dash_matches = list(_DASH_SPLIT_RE.finditer(stripped))
    if not dash_matches:
        return None

    chosen = None
    # 1. First dash whose RHS begins with a known /delegate RC instruction
    for match in dash_matches:
        rhs = stripped[match.end() :].lstrip()
        if _KNOWN_RC_INSTR_START_RE.match(rhs) is not None:
            chosen = match
            break

    # 2. First em-dash or en-dash separator (canonical /delegate form)
    if chosen is None:
        for match in dash_matches:
            if any(ch in match.group(0) for ch in _EM_EN_DASH_CHARS):
                chosen = match
                break

    # 3. Last dash whose RHS contains a known RC instruction anywhere
    if chosen is None:
        for match in reversed(dash_matches):
            rhs = stripped[match.end() :]
            if _KNOWN_RC_INSTR_ANY_RE.search(rhs) is not None:
                chosen = match
                break

    # 4. Fallback: first dash separator
    if chosen is None:
        chosen = dash_matches[0]

    item_part = stripped[: chosen.start()].strip()
    instr_part = stripped[chosen.end() :].strip()
    return item_part, instr_part


def is_mandatory_full_instruction(instr_part: str) -> bool:
    """Return True iff `instr_part` mandates `read in full` / `read as system instructions`."""
    if _NON_FULL_READ_RE.search(instr_part) is not None:
        return False
    return _MANDATORY_FULL_READ_RE.search(instr_part) is not None


def is_user_scope_item(item_part: str) -> bool:
    """Return True iff `item_part` explicitly targets user-scope files."""
    return _USER_SCOPE_RE.search(item_part) is not None


def extract_rc_path_refs(item_part: str, instr_part: str) -> list[str]:
    """Extract candidate file/directory path references from one RC entry."""
    refs: list[str] = []
    seen: set[str] = set()

    def _add(raw_ref: str) -> None:
        cleaned = raw_ref.strip().strip("`'\"()[]<>,;:")
        if not cleaned or _SKIP_GLOB_RE.match(cleaned):
            return
        for expanded in expand_braces(cleaned):
            if expanded not in seen:
                seen.add(expanded)
                refs.append(expanded)

    # Backticked paths in item_part (and explicit paths inside parentheticals of instr_part)
    for span in _BACKTICK_RE.findall(item_part):
        if _PATH_EXPR_RE.search(span):
            _add(span)
    for span in _BACKTICK_RE.findall(instr_part):
        if not _SKIP_GLOB_RE.match(span.strip()) and (
            "/" in span or "\\" in span or span.strip().lower().endswith(".md")
        ):
            _add(span)

    # Bare path expressions in item_part outside backticks
    without_bt = _BACKTICK_RE.sub(" ", item_part).strip()
    if " " in without_bt and _SPACED_SINGLE_PATH_RE.match(without_bt):
        _add(without_bt)
    for match in _PATH_EXPR_RE.finditer(without_bt):
        _add(match.group(0))

    return refs


def expand_user_scope_bare_ref(raw_ref: str, *, is_user_scope: bool) -> str | None:
    """Map bare filenames on explicit `user-scope` lines to user-home paths."""
    if not is_user_scope or "/" in raw_ref or "\\" in raw_ref or raw_ref.startswith("~"):
        return raw_ref
    lower = raw_ref.lower()
    if lower == "claude.md":
        return "~/.claude/CLAUDE.md"
    if lower == "gemini.md":
        return "~/.gemini/GEMINI.md"
    if lower == "agents.md":
        return "~/.gemini/config/AGENTS.md"
    return None


def parse_dir_spec(raw_ref: str) -> tuple[str, bool, bool]:
    """Return `(target_str, is_dir_spec, only_md)` for `dir/*.md`, `dir/*`, or `dir/`."""
    if raw_ref.endswith("/*.md") or raw_ref.endswith("\\*.md"):
        return raw_ref[:-5], True, True
    if raw_ref.endswith("/*") or raw_ref.endswith("\\*"):
        return raw_ref[:-2], True, False
    if raw_ref.endswith("/") or raw_ref.endswith("\\"):
        return raw_ref, True, True
    return raw_ref, False, False


__all__ = [
    "expand_braces",
    "expand_home_prefix",
    "expand_user_scope_bare_ref",
    "extract_rc_path_refs",
    "is_mandatory_full_instruction",
    "is_user_scope_item",
    "iter_required_context_lines",
    "locate_mission_brief",
    "parse_dir_spec",
    "resolve_brief_path",
    "split_rc_line",
]
