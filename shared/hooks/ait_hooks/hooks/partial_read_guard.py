"""ait_hooks.hooks.partial_read_guard -- observe-mode partial-read detector and tracker.

Intent:
    Purpose: Catch truncated file reads on mandatory full-read governance and
    mission-brief files across Antigravity, Cursor, Grok TUI, and Gemini CLI,
    track uncontinued partial reads per session in hardened temp state
    (`ait_hooks.state`, subdir `partial-reads/`), clear tracked entries once a
    follow-up read reaches the end of the file (EOF), and emit crisp
    observe-mode continuation and uncontinued-read notices (queued via
    `.pending-context.jsonl` -> `PreInvocation` on Antigravity) without ever
    blocking a tool call.
    Scope: Two-tier truncation detection (Tier 1 structured header/footer
    `event.tool_response` inspection + Tier 2 deterministic disk calculation
    against the 800-line / 46,080-byte read cap with `StartLine`/`EndLine` and
    `offset`/`limit` normalization), symlink-aware path resolution via
    `ait_hooks.lib.path_walk`, `#270` mandatory full-read scope filtering via
    `ait_hooks.lib.brief_parser`, intentional slice & binary file exclusions,
    stateful per-session uncontinued tracking (with disambiguated labels and
    same-turn Antigravity parallel-read deferral), harness-aware resume hints,
    and `hook_warn` telemetry (`src: "prg"`). NOT harness wire formatting
    (`adapters/`) or manifest dispatch (`registry.py`).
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
  When the harness sends `tool_response` / `tool_output` in the hook input (which
  the shared adapter helper preserves at both head and tail up to 4,096 chars),
  we inspect ONLY structured header/footer envelope lines outside numbered file
  content (and structured JSON metadata fields such as `"note"` or
  `"truncated": true`) so ordinary prose quoting read limits inside rules or
  briefs never false-positives:
  * Byte-cap cutoffs (`Partial read ... truncated at the 46080-byte limit`,
    extracting `ByteOffset=...` when present — while recognizing that a final
    chunk like `Showing bytes 46080-53385 of 53385` without `truncated at` has
    actually reached the end of the file (EOF)).
  * Line-cap cutoffs (`Showing lines 1-800 of 1200`, which has NO `"Partial read"`
    phrase at all!).
  * Generic structured truncation markers (`[... N more lines]`,
    `Output truncated`, etc.).

- **Tier 2 — Antigravity (where `PostToolUse` hides the tool output):**
  Antigravity tells `PostToolUse` *which* file was read and *which* range was
  requested (`Path`, `StartLine`, `EndLine`, `ByteOffset` — or `offset`/`limit`
  on harnesses that use offset-based ranges), but omits the text returned to the
  model. So when `event.tool_response` is empty, we resolve the real file path
  safely (anchored strictly to the session's working folder (`event.cwd`), never
  `os.getcwd()`, with a 40-hop symlink cycle guard via `ait_hooks.lib.path_walk`),
  stream the requested range directly from disk, and compare it against
  Antigravity's `800 lines / 46,080 bytes` per-call ceiling. If the file keeps
  going past that ceiling, we know for certain the read was cut off — and we
  compute the exact next `ByteOffset` / `StartLine` (or `offset` on Cursor,
  Grok TUI, and Gemini CLI) needed for the follow-up call.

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
    or `read as system instructions` inside the `## required-context` section of
    an active `*-brief.md` in the session scratch directory OR any `*-brief.md`
    already read during the session (for example, a delegate reading its brief
    from a parent's scratch directory; excluding `develop understanding...` and
    `read frontmatter only` items, capped at 5 briefs / 128 KB each).
- **Intentional slices are respected:** If the assistant asked for a specific
  small window with `StartLine`+`EndLine` or `offset`+`limit` set and that slice
  fits within `800 lines` and `46,080 bytes`, the read was deliberate — not an
  accidental cutoff — so the hook stays silent. (If that slice happens to reach
  the end of the file (EOF), it also clears any earlier pending cutoff on that
  file.)
- **Binary and media files are skipped:** Images, PDFs, Office docs, audio,
  video, archives, databases, and compiled binaries are always skipped by
  extension before either tier runs, and Tier 2 disk scans also skip any file
  containing a NUL (`\\x00`) byte in its first 512 bytes, because they are
  non-text or media formats rather than plain-text reads.

4. How it remembers and clears continued reads (the per-session notepad)
------------------------------------------------------------------------
For each session, the hook maintains a tiny private JSON file under the
hardened temp state directory (`partial-reads/<session_id>.json`, mode `0600`,
owned by the current user, auto-pruned after 7 days):

- **When a mandatory file `X` is cut off:** The hook writes `X` (using a clear
  disambiguated label like `delegate/SKILL.md` or `.claude/rules/cross-platform.md`)
  and its exact next offset/line onto the notepad, logs `hook_warn` telemetry
  (`src: "prg"`, `uncontinued: 0`), and emits one short harness-appropriate
  continuation hint (`ByteOffset=`/`StartLine=` on Antigravity; `offset=`/`limit`
  on Cursor, Grok TUI, and Gemini CLI).
- **When a follow-up read reads a middle chunk of `X`:** The notepad updates
  with the new next offset/line and stays helpful without scolding.
- **When a follow-up read reaches the end of the file (EOF):** The hook crosses
  `X` off the notepad and returns completely silent (no message, no telemetry).
- **When the assistant moves on to a different file `Y` while `X` is unfinished:**
  The hook spots `X` still sitting on the notepad, emits ONE crisp reminder
  naming the unfinished file `X` and how to resume it (`uncontinued: 1`), and
  marks `X` as already warned so later reads of files `Z`, `W`, ... never spam.
  On Antigravity, sibling reads launched in parallel within the same turn (while
  `X`'s notice is still undrained in `.pending-context.jsonl` or `stepIdx`
  matches) do NOT trigger a premature `uncontinued: 1` notice until after the
  next model turn (`PreInvocation`) has delivered the initial hint.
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
  notice into `.pending-context.jsonl` and delivers it cleanly at the next model
  turn (`PreInvocation`) — right before the assistant picks its next tool call.
- **Why Claude Code is excluded from this hook in `hooks-manifest.json`:**
  Claude Code's adapter strictly limits `PostToolUse` to `Write|Edit` (Claude
  Code's `Write|Edit`-only `PostToolUse` fast-path rule, Review Focus #6) so
  ordinary `Read` calls pay zero Python startup overhead. Excluding
  `claude-code` from `partial-read-guard`'s `harnesses` list preserves that
  fast-path invariant intact. (`codex` is likewise omitted because `codex` maps
  `file_read` to `""` in `hooks-manifest.json`.)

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
from ait_hooks.lib.brief_parser import (
    expand_user_scope_bare_ref,
    extract_rc_path_refs,
    is_mandatory_full_instruction,
    is_user_scope_item,
    iter_required_context_lines,
    parse_dir_spec,
    resolve_brief_path,
    split_rc_line,
)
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
OPENCODE_DEFAULT_MAX_LINES = 2000
OPENCODE_DEFAULT_MAX_BYTES = 51_200
PRUNE_MAX_AGE_DAYS = 7
BINARY_PEEK_BYTES = 512
MAX_BRIEF_FILES = 5
MAX_BRIEF_READ_BYTES = 131_072  # 128 KB cap per mission brief
MAX_LINE_COUNT_BYTES = 2 * 1024 * 1024  # 2 MB ceiling for full-file line tallying
MAX_PENDING_CONTEXT_PEEK_BYTES = 65_536  # 64 KB cap for undrained-notice check
_PENDING_CONTEXT_FILENAME = ".pending-context.jsonl"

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

# Tier 1 response patterns (evaluated strictly on structured header/footer envelope
# lines outside numbered file content so prose inside rules/briefs never false-positives).
_NUMBERED_CONTENT_LINE_RE = re.compile(r"^\s*\d+(?:[:|\t]|\u2192)")
_MARKDOWN_PROSE_LINE_RE = re.compile(r"^\s*(?:#{1,6}\s|[-*+]\s|>\s)")
_BACKTICK_INLINE_RE = re.compile(r"`[^`\n]{0,300}`")
_JSON_CONTENT_KEYS: frozenset[str] = frozenset(
    {"content", "text", "body", "file_content", "fileContent", "data", "output", "result"}
)
_JSON_TRUNC_BOOL_KEYS: frozenset[str] = frozenset(
    {"truncated", "is_truncated", "isTruncated", "has_more", "hasMore", "partial"}
)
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
        r"^\s*(?:\[|\(|<|--|output\s+|content\s+|file\s+|response\s+|result\s+)?"
        r"truncated\b[^\n]{0,60}\b(?:limit|bytes|lines|chars|characters)\b",
        re.IGNORECASE | re.MULTILINE,
    ),
    re.compile(
        r"^\s*(?:\[|\()?\d+\s+more\s+lines\s+(?:not\s+shown|omitted|remaining)\b",
        re.IGNORECASE | re.MULTILINE,
    ),
)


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
    explicit_byte_offset_hint: bool = False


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


def _display_label(resolved: Path, ctx: RuntimeContext, fallback: str = "") -> str:
    """Return a concise, disambiguated display label for `resolved`.

    Uses `<skill>/SKILL.md` for skill files, repo-relative paths (e.g.
    `.claude/rules/cross-platform.md`, `CLAUDE.md`) under `ctx.project_root`,
    `~/...` under `ctx.home`, and `<parent>/<name>` for ambiguous governance
    basenames outside both roots.
    """
    name = resolved.name or fallback
    name_lower = name.lower()

    if name_lower == "skill.md" and resolved.parent.name:
        return f"{resolved.parent.name}/{name}"

    if ctx.project_root is not None:
        for proj_base in (ctx.project_root,):
            candidates_root = [proj_base]
            try:
                resolved_root = proj_base.resolve()
                if resolved_root != proj_base:
                    candidates_root.append(resolved_root)
            except OSError:
                pass
            for root_cand in candidates_root:
                try:
                    rel = resolved.relative_to(root_cand).as_posix()
                except ValueError:
                    continue
                if rel and len(rel) <= 80:
                    return rel

    if ctx.home is not None:
        candidates_home = [ctx.home]
        try:
            resolved_home = ctx.home.resolve()
            if resolved_home != ctx.home:
                candidates_home.append(resolved_home)
        except OSError:
            pass
        for home_cand in candidates_home:
            try:
                rel_h = resolved.relative_to(home_cand).as_posix()
            except ValueError:
                continue
            if rel_h and len(rel_h) <= 78:
                return f"~/{rel_h}"

    if (name_lower in _ALWAYS_FULL_BASENAMES or name_lower.endswith(".md")) and resolved.parent.name:
        return f"{resolved.parent.name}/{name}"
    return name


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

        for line in iter_required_context_lines(brief_text):
            parts = split_rc_line(line)
            if parts is None:
                continue
            item_part, instr_part = parts

            if not is_mandatory_full_instruction(instr_part):
                continue

            is_user_scope = is_user_scope_item(item_part)
            for raw_ref in extract_rc_path_refs(item_part, instr_part):
                mapped_ref = expand_user_scope_bare_ref(raw_ref, is_user_scope=is_user_scope)
                if mapped_ref is None:
                    continue

                target_str, is_dir_spec, only_md = parse_dir_spec(mapped_ref)
                cand = resolve_brief_path(
                    target_str,
                    home=ctx.home,
                    bases=bases,
                    must_exist=True,
                    fallback_synthetic=True,
                )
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


def _normalize_read_range(
    read_range: Mapping[str, int] | None,
) -> tuple[int, int | None, int, bool]:
    """Normalize `start_line`/`end_line` and `offset`/`limit` into `(start_line, end_line, byte_offset, has_targeted_slice)`."""
    rr = read_range if isinstance(read_range, Mapping) else {}
    if "start_line" in rr:
        start_line = max(1, rr["start_line"])
    elif "offset" in rr:
        start_line = max(1, rr["offset"])
    else:
        start_line = 1

    end_line: int | None = None
    if "end_line" in rr:
        end_line = rr["end_line"]
    elif "limit" in rr:
        limit_val = rr["limit"]
        end_line = (start_line + limit_val - 1) if limit_val > 0 else (start_line - 1)

    byte_offset = max(0, rr.get("byte_offset", 0))
    has_targeted_slice = end_line is not None and (
        ("start_line" in rr and "end_line" in rr) or ("limit" in rr)
    )
    return start_line, end_line, byte_offset, has_targeted_slice


def _extract_text_envelope(text: str) -> tuple[str, str]:
    """Extract `(header_text, footer_text)` outside numbered file content lines.

    When numbered lines (`1: ...`, `10| ...`, `1\\t...`, `1→...`) are present,
    inspects ONLY lines strictly before the first numbered line and strictly
    after the last numbered line so file-body prose can never false-positive.
    When no numbered lines exist, filters out markdown body prose lines and
    backticked inline code spans while preserving structured tool headers/footers.
    """
    lines = text.splitlines()
    if not lines:
        return "", ""

    first_num: int | None = None
    last_num: int | None = None
    for idx, line in enumerate(lines):
        if _NUMBERED_CONTENT_LINE_RE.match(line):
            if first_num is None:
                first_num = idx
            last_num = idx

    if first_num is not None and last_num is not None:
        header_text = "\n".join(lines[:first_num])
        footer_text = "\n".join(lines[last_num + 1 :])
        return header_text, footer_text

    # Unnumbered text: keep non-markdown lines with inline backtick code stripped
    kept: list[str] = []
    for line in lines:
        if _MARKDOWN_PROSE_LINE_RE.match(line):
            continue
        cleaned = _BACKTICK_INLINE_RE.sub(" ", line)
        if cleaned.strip():
            kept.append(cleaned)
    return "\n".join(kept), ""


def _extract_tier1_envelope(tool_response: str) -> tuple[str, str, bool]:
    """Return `(header_text, footer_text, meta_bool_truncated)` from `tool_response`."""
    stripped = tool_response.strip()
    if stripped.startswith(("{", "[")):
        try:
            parsed = json.loads(stripped)
        except (ValueError, json.JSONDecodeError):
            parsed = None
        if isinstance(parsed, dict):
            meta_truncated = False
            meta_parts: list[str] = []
            header_parts: list[str] = []
            footer_parts: list[str] = []
            for key, val in parsed.items():
                if key in _JSON_TRUNC_BOOL_KEYS and val is True:
                    meta_truncated = True
                elif isinstance(val, str) and val.strip():
                    if key in _JSON_CONTENT_KEYS:
                        h_part, f_part = _extract_text_envelope(val)
                        if h_part:
                            header_parts.append(h_part)
                        if f_part:
                            footer_parts.append(f_part)
                    else:
                        meta_parts.append(val)
            header_text = "\n".join([*header_parts, *meta_parts])
            footer_text = "\n".join(footer_parts)
            return header_text, footer_text, meta_truncated

    header_text, footer_text = _extract_text_envelope(tool_response)
    return header_text, footer_text, False


def _detect_tier1(
    tool_response: str,
    read_range: Mapping[str, int],
    *,
    resolved: Path,
    max_bytes: int,
    extra_markers: list[str],
) -> _TruncationInfo:
    """Inspect structured `event.tool_response` envelope for byte-cap, line-cap, or generic cutoffs."""
    _start_line, end_line, byte_offset, has_targeted_slice = _normalize_read_range(read_range)
    header_text, footer_text, meta_bool_truncated = _extract_tier1_envelope(tool_response)
    envelope_parts = [part for part in (header_text, footer_text) if part]
    envelope_text = "\n".join(envelope_parts)

    m_bytes = _SHOWING_BYTES_RE.search(envelope_text)
    m_byte_limit = _BYTE_LIMIT_TRUNC_RE.search(envelope_text)
    m_byte_offset = _BYTE_OFFSET_HINT_RE.search(envelope_text)
    m_lines = _SHOWING_LINES_RE.search(envelope_text) or _LINES_OF_RE.search(envelope_text)
    has_partial_read = _PARTIAL_READ_STRUCTURED_RE.search(envelope_text) is not None

    b_end: int | None = int(m_bytes.group(2)) if m_bytes else None
    b_total: int | None = int(m_bytes.group(3)) if m_bytes else None
    l_end: int | None = int(m_lines.group(2)) if m_lines else None
    l_total: int | None = int(m_lines.group(3)) if m_lines else None

    # 1. Byte-cap detection (carefully handling final ByteOffset chunks whose header still
    #    starts with "Partial read" while showing bytes N-Total of Total without "truncated at").
    bytes_reached_end = (
        m_bytes is not None and b_end is not None and b_total is not None and b_end >= b_total
    )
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
            next_bo = byte_offset + max_bytes
        return _TruncationInfo(
            truncated=True,
            reached_eof=False,
            kind="byte_cap",
            next_byte_offset=next_bo,
            total_bytes=b_total,
            total_lines=l_total,
            explicit_byte_offset_hint=m_byte_offset is not None,
        )

    # 2. Line-cap detection ("Showing lines 1-800 of 1200" -- has NO "Partial read" substring!)
    if m_lines is not None and l_end is not None and l_total is not None:
        if l_end < l_total:
            if has_targeted_slice and end_line is not None and l_end >= end_line:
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
        # Complete line-range header (e.g. "Showing lines 1-3 of 3") without byte-cap signal
        if not meta_bool_truncated:
            return _TruncationInfo(
                truncated=False,
                reached_eof=True,
                total_bytes=b_total,
                total_lines=l_total,
            )

    if bytes_reached_end and not meta_bool_truncated:
        return _TruncationInfo(
            truncated=False,
            reached_eof=True,
            total_bytes=b_total,
            total_lines=l_total,
        )

    # 3. Structured JSON boolean flag or generic envelope truncation markers
    if meta_bool_truncated:
        return _TruncationInfo(truncated=True, reached_eof=False, kind="marker")
    for pat in _GENERIC_TRUNC_RES:
        if pat.search(envelope_text) is not None:
            return _TruncationInfo(truncated=True, reached_eof=False, kind="marker")
    for lit in extra_markers:
        if lit and lit in envelope_text:
            return _TruncationInfo(truncated=True, reached_eof=False, kind="marker")

    # 4. Clean non-truncated response
    if has_targeted_slice and end_line is not None:
        disk_lines = _count_disk_lines_bounded(resolved)
        reached = disk_lines is not None and end_line >= disk_lines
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

    start_line, end_line, byte_offset, _has_slice = _normalize_read_range(read_range)
    has_end = end_line is not None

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


def _extract_step_idx(raw: Mapping[str, Any] | None) -> int | None:
    """Extract Antigravity `stepIdx` (non-bool int) if present in raw payload."""
    if not isinstance(raw, Mapping):
        return None
    for key in ("stepIdx", "step_idx"):
        val = raw.get(key)
        if isinstance(val, int) and not isinstance(val, bool):
            return val
    return None


def _pending_context_file(event: CanonicalEvent, ctx: RuntimeContext) -> Path | None:
    """Locate Antigravity's `.pending-context.jsonl` queue file without creating dirs."""
    if ctx.session_dir is not None:
        return ctx.session_dir / _PENDING_CONTEXT_FILENAME
    if isinstance(event.raw, Mapping):
        art_dir = event.raw.get("artifactDirectoryPath")
        if isinstance(art_dir, str) and art_dir.strip():
            return Path(art_dir) / "scratch" / _PENDING_CONTEXT_FILENAME
    return None


def _pending_notice_is_undrained(
    entry: Mapping[str, Any],
    event: CanonicalEvent,
    ctx: RuntimeContext,
) -> bool:
    """Return True if `entry`'s immediate notice is still queued in `.pending-context.jsonl`."""
    queue_path = _pending_context_file(event, ctx)
    if queue_path is None:
        return False
    try:
        st = os.lstat(queue_path)
    except OSError:
        return False
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode) or st.st_size <= 0:
        return False
    try:
        with open(queue_path, "rb") as fh:
            raw_text = fh.read(MAX_PENDING_CONTEXT_PEEK_BYTES).decode("utf-8", errors="replace")
    except OSError:
        return False

    entry_notice = entry.get("notice")
    entry_label = str(entry.get("basename") or entry.get("file") or "")
    prefix_needle = f"[partial-read-guard] {entry_label}" if entry_label else ""

    for line in raw_text.splitlines():
        line_str = line.strip()
        if not line_str:
            continue
        queued_text = line_str
        try:
            rec = json.loads(line_str)
            if isinstance(rec, dict):
                raw_field = rec.get("text") if isinstance(rec.get("text"), str) else rec.get("context")
                if isinstance(raw_field, str):
                    queued_text = raw_field
        except (ValueError, json.JSONDecodeError):
            pass
        if isinstance(entry_notice, str) and entry_notice and entry_notice in queued_text:
            return True
        if prefix_needle and prefix_needle in queued_text:
            return True
    return False


def _is_same_turn_parallel_antigravity(
    entry: Mapping[str, Any],
    event: CanonicalEvent,
    ctx: RuntimeContext,
    current_step_idx: int | None,
) -> bool:
    """Return True when an Antigravity read is a same-turn parallel sibling of `entry`."""
    if event.harness != "antigravity":
        return False
    entry_step = entry.get("step_idx")
    if (
        current_step_idx is not None
        and isinstance(entry_step, int)
        and not isinstance(entry_step, bool)
        and entry_step == current_step_idx
    ):
        return True
    return _pending_notice_is_undrained(entry, event, ctx)


def _uses_antigravity_params(harness: str) -> bool:
    return not harness or harness.strip().lower() == "antigravity"


def _format_truncation_notice(
    label: str,
    trunc: _TruncationInfo,
    *,
    max_lines: int,
    max_bytes: int,
    harness: str = "",
) -> str:
    agy_params = _uses_antigravity_params(harness)
    if trunc.kind == "byte_cap" and trunc.next_byte_offset is not None:
        use_byte_offset_param = agy_params or trunc.explicit_byte_offset_hint
        if use_byte_offset_param:
            resume_clause = f"Continue reading with ByteOffset={trunc.next_byte_offset} before acting."
        else:
            resume_clause = "Continue reading the remaining content (using offset/limit) to EOF before acting."
        if trunc.total_bytes is not None:
            return (
                f"[partial-read-guard] {label} was truncated at the {max_bytes:,}-byte limit "
                f"({trunc.next_byte_offset:,}/{trunc.total_bytes:,} B; mandatory full-read file). "
                f"{resume_clause}"
            )
        return (
            f"[partial-read-guard] {label} was truncated at the byte limit "
            f"(mandatory full-read file). {resume_clause}"
        )
    if trunc.kind == "line_cap" and trunc.next_start_line is not None:
        shown_end = max(1, trunc.next_start_line - 1)
        if agy_params:
            resume_clause = f"Continue reading with StartLine={trunc.next_start_line} before acting."
        else:
            resume_clause = (
                f"Continue reading with offset={trunc.next_start_line} (and limit) before acting."
            )
        if trunc.total_lines is not None:
            return (
                f"[partial-read-guard] {label} was truncated at line {shown_end} of "
                f"{trunc.total_lines} (mandatory full-read file). {resume_clause}"
            )
        return (
            f"[partial-read-guard] {label} was truncated at the {max_lines}-line limit "
            f"(mandatory full-read file). {resume_clause}"
        )
    return (
        f"[partial-read-guard] {label} was partially read (mandatory full-read file). "
        "Continue reading the remaining content to EOF before acting."
    )


def _format_uncontinued_notice(
    entry: Mapping[str, Any],
    current_label: str,
    *,
    harness: str = "",
) -> str:
    entry_label = str(entry.get("basename") or entry.get("file") or "mandatory file")
    next_bo = entry.get("next_byte_offset")
    next_sl = entry.get("next_start_line")
    agy_params = _uses_antigravity_params(harness)
    explicit_bo = entry.get("explicit_byte_offset_hint") is True
    if isinstance(next_bo, int) and not isinstance(next_bo, bool) and next_bo > 0:
        resume_hint = f"ByteOffset={next_bo}" if (agy_params or explicit_bo) else "offset/limit to EOF"
    elif isinstance(next_sl, int) and not isinstance(next_sl, bool) and next_sl > 0:
        resume_hint = f"StartLine={next_sl}" if agy_params else f"offset={next_sl}"
    else:
        resume_hint = "to EOF"
    return (
        f"[partial-read-guard] Uncontinued partial read: {entry_label} was not finished "
        f"before reading {current_label}. Resume {entry_label} ({resume_hint}) to read it in full."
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

    default_max_lines = OPENCODE_DEFAULT_MAX_LINES if event.harness == "opencode" else DEFAULT_MAX_LINES
    default_max_bytes = OPENCODE_DEFAULT_MAX_BYTES if event.harness == "opencode" else DEFAULT_MAX_BYTES
    max_lines = _positive_int(cfg, "max_lines", default_max_lines)
    max_bytes = _positive_int(cfg, "max_bytes", default_max_bytes)
    tmp_root = _tmp_root_from_config(cfg)
    raw_extra_markers = cfg.get("truncation_markers")
    extra_markers: list[str] = (
        [m for m in raw_extra_markers if isinstance(m, str) and m]
        if isinstance(raw_extra_markers, list)
        else []
    )

    canon_key = _canon_key(resolved)
    label = _display_label(resolved, ctx, fallback=event.file_path)
    safe_sid = sanitize_token(event.session_id, default="")
    current_step_idx = _extract_step_idx(event.raw)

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
    # is still uncontinued (emit once per uncontinued file, then mark warned_uncontinued=True;
    # defer on Antigravity same-turn parallel reads until PreInvocation drains the first notice).
    for other_key, entry in pending.items():
        if other_key == canon_key:
            continue
        if entry.get("warned_uncontinued") is True:
            continue
        if _is_same_turn_parallel_antigravity(entry, event, ctx, current_step_idx):
            continue
        entry["warned_uncontinued"] = True
        state_dirty = True
        entry_label = str(entry.get("basename") or entry.get("file") or "file")
        entry_kind = str(entry.get("kind") or "unknown")
        uncontinued_files.append(entry_label)
        notices.append(_format_uncontinued_notice(entry, label, harness=event.harness))
        telemetry.append(
            {
                "type": "hook_warn",
                "src": "prg",
                "d": {"file": entry_label, "kind": entry_kind, "uncontinued": 1},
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
                immediate_notice = _format_truncation_notice(
                    label,
                    trunc,
                    max_lines=max_lines,
                    max_bytes=max_bytes,
                    harness=event.harness,
                )
                pending[canon_key] = {
                    "file": str(resolved),
                    "basename": label,
                    "kind": trunc.kind,
                    "next_byte_offset": trunc.next_byte_offset,
                    "next_start_line": trunc.next_start_line,
                    "total_bytes": trunc.total_bytes,
                    "total_lines": trunc.total_lines,
                    "explicit_byte_offset_hint": trunc.explicit_byte_offset_hint,
                    "step_idx": current_step_idx,
                    "notice": immediate_notice,
                    "warned_uncontinued": False,
                }
                state_dirty = True
                notices.append(immediate_notice)
                telemetry.append(
                    {
                        "type": "hook_warn",
                        "src": "prg",
                        "d": {"file": label, "kind": trunc.kind, "uncontinued": 0},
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
