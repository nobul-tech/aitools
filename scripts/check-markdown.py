#!/usr/bin/env python3
"""check-markdown.py -- pure Python 3.10+ stdlib Markdown linter and doc hygiene checker.

Intent:
    Purpose: Verify Markdown syntax, formatting, relative links and GitHub-slug
    heading anchors, intent block shape, ASCII diagram hygiene, cross-file prose
    duplication, advisory plain-positive instruction prose, and macOS metadata
    cleanliness across macOS, Linux, and Windows with zero Node/npx/bunx dependency.
    Scope: Built-in core MD* rules, relative link/anchor checks, --check-intent /
    --strict-intent per shared/skills/intent-writing/references/shape.md, ASCII
    diagram checks, --dupes, --instructions (WARN-only), --check-macos-meta,
    git target selection (--staged, --base, --all, explicit files), and optional
    --engine auto|python|cli2 delegation to global markdownlint-cli2 when on PATH.
    Relative positional file paths resolve under --root first when --root DIR is
    explicitly supplied (falling back to CWD if absent under DIR), and under CWD
    first when --root is omitted. Auto-scan discovery (--staged, --base, --all)
    skips ignored dirs, vendored skills (scripts/vendored-skills.json), and
    RELEASE_NOTES.md (append-only changelog; also exempt from INTENT001/DUPE001,
    though explicit positional invocation still checks MD* rules).
    Audience: Pre-commit Step 22, CI workflows across macOS/Linux/Windows,
    doc-reviewer subagents, and all aitools developers and agents.

Usage:
    macOS / Linux (bash):
        python3 scripts/check-markdown.py --help
        python3 scripts/check-markdown.py shared/skills/intent-writing/references/shape.md
        python3 scripts/check-markdown.py --staged --check-intent
        python3 scripts/check-markdown.py --base origin/main --check-intent --dupes --instructions

    Windows (PowerShell):
        python scripts/check-markdown.py --help
        python scripts/check-markdown.py shared/skills/intent-writing/references/shape.md
        python scripts/check-markdown.py --staged --check-intent
        python scripts/check-markdown.py --base origin/main --check-intent --dupes --instructions

Exit codes:
    0 = clean (zero errors; warnings alone exit 0)
    1 = one or more error findings
    2 = usage, config, git, or environment error

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

MIN_DUPE_WORDS = 12
LINE_LENGTH_LIMIT = 80
# Last run of non-whitespace on a line. markdownlint (re2js) treats only ASCII
# space, tab, CR, LF and FF as whitespace, so a no-break space is not one here.
MD013_LAST_RUN_RE = re.compile(r"[^ \t\n\r\f]*$")
GFM_DELIM_CELL_RE = re.compile(r"^:?-+:?$")
UNESCAPED_PIPE_RE = re.compile(r"(?<!\\)\|")
# Start of an HTML block (CommonMark allows up to three leading spaces).
HTML_BLOCK_START_RE = re.compile(r"^[ \t]{0,3}<")
# A list item with no content: the marker alone on its line.
EMPTY_LIST_ITEM_RE = re.compile(r"^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]*$")

IGNORED_DIRS: frozenset[str] = frozenset(
    {
        ".git",
        ".scratch",
        ".aitools",
        "deploy",
        "harvesting",
        "node_modules",
    }
)

DUPES_EXEMPT_PREFIXES: tuple[str, ...] = (
    "deploy/",
    "harvesting/",
    ".scratch/",
    ".aitools/",
)
DUPES_EXEMPT_EXACT: frozenset[str] = frozenset({"RELEASE_NOTES.md"})

AUTO_SCAN_EXEMPT_EXACT: frozenset[str] = frozenset({"RELEASE_NOTES.md"})

INTENT_EXEMPT_PREFIXES: tuple[str, ...] = (
    "deploy/",
    "harvesting/",
    ".scratch/",
    ".aitools/",
)
INTENT_EXEMPT_EXACT: frozenset[str] = frozenset({"RELEASE_NOTES.md"})

CLI2_BANNER_PREFIXES: tuple[str, ...] = (
    "markdownlint-cli2 ",
    "Finding:",
    "Linting:",
    "Summary:",
)
CLI2_DIAG_RE = re.compile(
    r"^(?P<file>(?:[A-Za-z]:)?[^:\r\n]+):(?P<line>\d+)(?::(?P<col>\d+))?\s+"
    r"(?:\[?(?P<level>error|warning)\]?\s+)?"
    r"(?P<rule>MD\d{3})(?:/(?P<alias>[A-Za-z0-9_/-]+))?(?:\s+(?P<msg>.+))?$"
)

FENCE_OPEN_RE = re.compile(r"^([ \t]*(?:>[ \t]*)*)(`{3,}|~{3,})(.*)$")
ATX_HEADING_RE = re.compile(r"^[ \t]{0,3}(#{1,6})(?:[ \t]+(.*?)(?:[ \t]+#+[ \t]*)?|[ \t]*)$")
THEMATIC_BREAK_RE = re.compile(r"^[ \t]{0,3}(?:(-[ \t]*){3,}|(\*[ \t]*){3,}|(_[ \t]*){3,})$")
UL_ITEM_RE = re.compile(r"^([ \t]*)([-*+])([ \t]+)(.*)$")
BQ_UL_ITEM_RE = re.compile(r"^[ \t]*(?:>[ \t]*)+([-*+])([ \t]+)(.*)$")
OL_ITEM_RE = re.compile(r"^([ \t]*)(\d+[.)])([ \t]+)(.*)$")
TABLE_SEP_RE = re.compile(
    r"^[ \t]*\|?[ \t]*:?-{3,}:?[ \t]*(?:\|[ \t]*:?-{3,}:?[ \t]*)+\|?[ \t]*$"
)
TABLE_SINGLE_SEP_RE = re.compile(r"^[ \t]*\|[ \t]*:?-{3,}:?[ \t]*\|[ \t]*$")
BLOCKQUOTE_PREFIX_RE = re.compile(r"^[ \t]{0,3}(?:>[ \t]*)+")
LEGACY_INTENT_RE = re.compile(r"\*\*Intent\*\*\s*:", re.IGNORECASE)
INLINE_INTENT_SLOTS_RE = re.compile(r"\*\*(?:Purpose|Scope|Audience)\*\*", re.IGNORECASE)

BOX_BORDER_RE = re.compile(r"\+[-=]{2,}(?:[-=+]*)\+")
UNICODE_BOX_RE = re.compile(r"[\u2500-\u257f\u2580-\u259f]")

EXTERNAL_SCHEME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")
WORD_TOKEN_RE = re.compile(r"[A-Za-z0-9]+(?:['\u2019-][A-Za-z0-9]+)*")
NON_SENTENCE_ABBREV_RE = re.compile(
    r"(?:^|[\s(])(?:e\.g|i\.e|etc|vs|cf|approx|al|mr|mrs|ms|dr|jr|sr|st|no|fig|eq|vol|rev|v\d+(?:\.\d+)*|[a-z])$",
    re.IGNORECASE,
)

BOOSTER_RE = re.compile(r"\b(MUST|ALWAYS|NEVER|NOT|CRITICAL|IMPORTANT|REQUIRED)\b")
NEGATED_OPENING_RE = re.compile(r"^(?:do\s+not|don['\u2019]t|never|not)\b", re.IGNORECASE)
EXEMPT_TABLE_HEADING_RE = re.compile(
    r"\b(?:rationalizations?|common\s+mistakes?|common\s+failures?|red\s+flags?|anti-patterns?|excuses?)\b",
    re.IGNORECASE,
)
EXEMPT_TABLE_HEADER_RE = re.compile(
    r"\b(?:excuse|rationalization|red\s+flag|miss)\b",
    re.IGNORECASE,
)

DEFAULT_CLI2_CONFIG: dict[str, object] = {
    "config": {
        "default": True,
        "MD013": {
            "line_length": 80,
            "tables": False,
            "code_blocks": False,
            "strict": False,
            "stern": False,
        },
        "MD024": {"siblings_only": True},
        "MD060": False,
    },
    "overrides": [
        {
            "filter": [
                "**/CLAUDE.md",
                "shared/rules/*.md",
                ".claude/rules/*.md",
                ".cursor/rules/*.mdc",
            ],
            "config": {"MD041": False},
            "combine": "merge",
        }
    ],
}


@dataclass(frozen=True)
class Finding:
    file: str
    line: int
    severity: str  # "ERROR" or "WARN"
    rule: str
    message: str


@dataclass(frozen=True)
class FenceBlock:
    open_idx: int
    close_idx: int | None
    char: str
    length: int
    info: str
    lang: str
    bq_depth: int


@dataclass(frozen=True)
class Heading:
    line_idx: int
    level: int
    raw_text: str
    slug: str


@dataclass
class ParsedDoc:
    has_bom: bool
    has_crlf: bool
    has_missing_trailing_lf: bool
    has_extra_trailing_lf: bool
    text: str
    lines: list[str]
    frontmatter_end: int
    fences: list[FenceBlock]
    in_fence_lines: set[int]
    html_comment_lines: set[int]
    clean_lines: list[str]
    headings: list[Heading]
    table_lines: set[int]


@dataclass(frozen=True)
class ExtractedSentence:
    line: int
    text: str
    normalized: str
    word_count: int


def is_macos_metadata(name: str) -> bool:
    """Return True for macOS Finder / AppleDouble metadata filenames."""
    return name == ".DS_Store" or name.startswith("._")


def to_posix(rel: str) -> str:
    """Normalize a path string to clean POSIX forward slashes."""
    out = rel.replace("\\", "/")
    while out.startswith("./"):
        out = out[2:]
    return out


def display_rel(path: Path, root: Path) -> str:
    """Return POSIX path relative to root when inside root, else POSIX absolute path."""
    resolved = path.resolve()
    root_resolved = root.resolve()
    try:
        return resolved.relative_to(root_resolved).as_posix()
    except ValueError:
        return resolved.as_posix()


def is_under_root(path: Path, root: Path) -> str | None:
    """Return POSIX path relative to root if path is inside root, else None."""
    try:
        return path.resolve().relative_to(root.resolve()).as_posix()
    except ValueError:
        return None


def mask_code_spans(text: str) -> str:
    """Replace CommonMark backtick code spans with spaces of equal length."""
    chars = list(text)
    n = len(chars)
    i = 0
    while i < n:
        if chars[i] != "`":
            i += 1
            continue
        tick_count = 0
        while i + tick_count < n and chars[i + tick_count] == "`":
            tick_count += 1
        open_end = i + tick_count
        j = open_end
        close_start = -1
        while j < n:
            if chars[j] != "`":
                j += 1
                continue
            run = 0
            while j + run < n and chars[j + run] == "`":
                run += 1
            if run == tick_count:
                close_start = j
                break
            j += run
        if close_start != -1:
            for k in range(i, close_start + tick_count):
                chars[k] = " "
            i = close_start + tick_count
        else:
            i = open_end
    return "".join(chars)


def mask_excluded_spans(text: str) -> str:
    """Mask inline code spans and double-quoted strings with spaces, keeping char indices aligned."""
    chars = list(mask_code_spans(text))
    n = len(chars)
    i = 0
    while i < n:
        ch = chars[i]
        if ch not in ('"', "\u201c"):
            i += 1
            continue
        closing = '"' if ch == '"' else "\u201d"
        j = i + 1
        close_idx = -1
        while j < n:
            if chars[j] == "\\" and ch == '"' and j + 1 < n:
                j += 2
                continue
            if chars[j] == closing:
                close_idx = j
                break
            j += 1
        if close_idx != -1:
            inner_end = close_idx - 1
            while inner_end > i and chars[inner_end].isspace():
                inner_end -= 1
            terminal = chars[inner_end] if inner_end > i else ""
            for k in range(i, close_idx + 1):
                chars[k] = " "
            if terminal in (".", "!", "?"):
                chars[close_idx] = terminal
            i = close_idx + 1
        else:
            i += 1
    return "".join(chars)


def github_slug(heading_text: str) -> str:
    """Slugify heading text following GitHub's github-slugger rules."""
    text = heading_text.strip()
    # Unwrap links and images to visible text.
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"\[([^\]]+)\]\[[^\]]*\]", r"\1", text)
    # Unwrap inline code spans.
    text = re.sub(r"`+([^`]+)`+", r"\1", text)
    # Strip HTML tags.
    text = re.sub(r"<[^>]+>", "", text)
    # Strip emphasis markers while preserving literal underscores inside identifiers.
    text = re.sub(r"\*\*([^*]+)\*\*", r"\1", text)
    text = re.sub(r"__([^_]+)__", r"\1", text)
    text = re.sub(r"\*([^*]+)\*", r"\1", text)
    text = re.sub(r"(?<!\w)_([^_]+)_(?!\w)", r"\1", text)
    text = text.lower().strip()
    # Keep Unicode letters/digits/underscore, hyphens, and spaces.
    out_chars: list[str] = []
    for ch in text:
        if ch == " ":
            out_chars.append("-")
        elif ch == "-" or ch == "_" or ch.isalnum():
            out_chars.append(ch)
    return "".join(out_chars)


def _strip_html_comments_line(line: str, in_comment: bool) -> tuple[str, bool]:
    """Strip HTML comment spans from a line, ignoring <!-- inside inline code spans."""
    if not in_comment and "<!--" not in line:
        return line, False

    out = line
    if in_comment:
        end_idx = out.find("-->")
        if end_idx == -1:
            return "", True
        in_comment = False
        out = out[end_idx + 3 :]

    while True:
        masked = mask_code_spans(out)
        open_idx = masked.find("<!--")
        if open_idx == -1:
            break
        close_idx = out.find("-->", open_idx + 4)
        if close_idx == -1:
            out = out[:open_idx]
            in_comment = True
            break
        out = out[:open_idx] + " " + out[close_idx + 3 :]
    return out, in_comment


def _is_table_sep(line: str) -> bool:
    return bool(TABLE_SEP_RE.match(line) or TABLE_SINGLE_SEP_RE.match(line))


def _gfm_row_cells(text: str) -> list[str]:
    """Split a GFM table row into cells on unescaped pipes, dropping the outer pipes."""
    s = text.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    return [cell.strip() for cell in UNESCAPED_PIPE_RE.split(s)]


def _is_gfm_delim_row(text: str) -> bool:
    """True for a GFM delimiter row: pipe-separated cells of :?-+:? only."""
    if not UNESCAPED_PIPE_RE.search(text):
        return False
    cells = _gfm_row_cells(text)
    return bool(cells) and all(GFM_DELIM_CELL_RE.match(cell) for cell in cells)


def _split_blockquote(raw: str) -> tuple[int, str]:
    """Return (blockquote depth, text after the blockquote markers)."""
    m = BLOCKQUOTE_PREFIX_RE.match(raw)
    if m is None:
        return 0, raw
    return m.group(0).count(">"), raw[m.end():]


def _md013_table_lines(doc: ParsedDoc) -> set[int]:
    """Line indices of GFM tables as markdownlint sees them (MD013 tables: false).

    A table is a header row with an unescaped pipe, followed by a delimiter row
    with the same number of cells at the same blockquote depth, plus the rows
    after it up to a blank line, a line with no unescaped pipe, a heading, a
    fence, a thematic break, a list item (empty or not), an HTML block or
    comment, a line indented four or more characters past the header (a tab
    counts as one), or a change of blockquote depth. Each stop ends the table
    early rather than late. This matches markdownlint on every file in lint
    scope and on the MD013 parity cases; it does not track list or HTML-block
    context, so a header with a pipe inside an HTML block, or a row with a pipe
    dedented out of a list item, can still be taken for a table. The header
    itself may be indented: a table indented inside a list item is a table,
    and an indented code block is exempt from MD013 too (code_blocks: false).
    Stricter than doc.table_lines, which also counts any line that starts with
    a pipe.
    """
    skip = doc.in_fence_lines | doc.html_comment_lines
    lines = doc.clean_lines
    found: set[int] = set()
    i = doc.frontmatter_end
    while i + 1 < len(lines):
        if i in skip or (i + 1) in skip:
            i += 1
            continue
        depth, head = _split_blockquote(lines[i])
        delim_depth, delim = _split_blockquote(lines[i + 1])
        if (
            depth != delim_depth
            or not UNESCAPED_PIPE_RE.search(head)
            or not _is_gfm_delim_row(delim)
            or len(_gfm_row_cells(head)) != len(_gfm_row_cells(delim))
        ):
            i += 1
            continue
        found.update((i, i + 1))
        head_indent = len(head) - len(head.lstrip(" \t"))
        j = i + 2
        while j < len(lines) and j not in skip:
            row_depth, row = _split_blockquote(lines[j])
            if (
                row_depth != depth
                or row.strip() == ""
                or not UNESCAPED_PIPE_RE.search(row)
                or len(row) - len(row.lstrip(" \t")) >= head_indent + 4
                or ATX_HEADING_RE.match(row)
                or FENCE_OPEN_RE.match(row)
                or THEMATIC_BREAK_RE.match(row)
                or UL_ITEM_RE.match(row)
                or OL_ITEM_RE.match(row)
                or EMPTY_LIST_ITEM_RE.match(row)
                or HTML_BLOCK_START_RE.match(row)
            ):
                break
            found.add(j)
            j += 1
        i = j
    return found


def parse_document(raw_bytes: bytes) -> ParsedDoc:
    """Parse raw UTF-8 bytes of a Markdown file into structural elements."""
    has_bom = raw_bytes.startswith(b"\xef\xbb\xbf")
    body_bytes = raw_bytes[3:] if has_bom else raw_bytes
    text_raw = body_bytes.decode("utf-8")

    has_crlf = "\r" in text_raw
    text = text_raw.replace("\r\n", "\n").replace("\r", "\n")

    has_missing_trailing_lf = bool(text) and not text.endswith("\n")
    has_extra_trailing_lf = text.endswith("\n\n")

    if not text:
        lines: list[str] = []
    elif text.endswith("\n"):
        lines = text[:-1].split("\n")
    else:
        lines = text.split("\n")

    # 1. YAML frontmatter (only starting at line 1 with a closing --- or ...).
    frontmatter_end = 0
    if lines and lines[0] == "---":
        for i in range(1, len(lines)):
            if lines[i] in ("---", "..."):
                frontmatter_end = i + 1
                break

    # 2. Fenced code blocks (CommonMark matching fence char and length >= opening_len).
    fences: list[FenceBlock] = []
    in_fence_lines: set[int] = set()
    open_fence: tuple[int, str, int, str, str, int] | None = None

    for i in range(frontmatter_end, len(lines)):
        line = lines[i]
        if open_fence is not None:
            o_idx, o_char, o_len, o_info, o_lang, o_bq = open_fence
            in_fence_lines.add(i)
            candidate = line
            if o_bq > 0:
                stripped_bq = BLOCKQUOTE_PREFIX_RE.sub("", candidate, count=1)
                candidate = stripped_bq
            close_pat = rf"^[ \t]*{re.escape(o_char)}{{{o_len},}}[ \t]*$"
            if re.match(close_pat, candidate):
                fences.append(
                    FenceBlock(
                        open_idx=o_idx,
                        close_idx=i,
                        char=o_char,
                        length=o_len,
                        info=o_info,
                        lang=o_lang,
                        bq_depth=o_bq,
                    )
                )
                open_fence = None
            continue

        m = FENCE_OPEN_RE.match(line)
        if m is not None:
            prefix, marker, info = m.group(1), m.group(2), m.group(3)
            fchar = marker[0]
            # Per CommonMark, backtick fence info strings cannot contain backticks.
            if fchar == "`" and "`" in info:
                continue
            bq_depth = prefix.count(">")
            info_stripped = info.strip()
            lang = info_stripped.split()[0] if info_stripped else ""
            open_fence = (i, fchar, len(marker), info_stripped, lang, bq_depth)
            in_fence_lines.add(i)

    if open_fence is not None:
        o_idx, o_char, o_len, o_info, o_lang, o_bq = open_fence
        fences.append(
            FenceBlock(
                open_idx=o_idx,
                close_idx=None,
                char=o_char,
                length=o_len,
                info=o_info,
                lang=o_lang,
                bq_depth=o_bq,
            )
        )

    # 3. HTML comments outside frontmatter and fenced code blocks.
    clean_lines = list(lines)
    html_comment_lines: set[int] = set()
    in_comment = False
    for i in range(frontmatter_end, len(lines)):
        if i in in_fence_lines:
            continue
        raw = lines[i]
        cleaned, in_comment = _strip_html_comments_line(raw, in_comment)
        clean_lines[i] = cleaned
        if raw.strip() != "" and cleaned.strip() == "":
            html_comment_lines.add(i)

    # 4. Tables outside frontmatter, fences, and HTML comments.
    table_lines: set[int] = set()
    for i in range(frontmatter_end, len(lines)):
        if i in in_fence_lines or i in html_comment_lines:
            continue
        raw = clean_lines[i]
        if raw.lstrip().startswith("|") or _is_table_sep(raw):
            table_lines.add(i)
        elif (
            "|" in raw
            and i + 1 < len(lines)
            and (i + 1) not in in_fence_lines
            and (i + 1) not in html_comment_lines
            and _is_table_sep(clean_lines[i + 1])
        ):
            table_lines.add(i)
        elif i - 1 in table_lines and "|" in raw and raw.strip() != "":
            table_lines.add(i)

    # 5. ATX headings with GitHub deduplicated slugs.
    headings: list[Heading] = []
    slug_counts: dict[str, int] = {}
    for i in range(frontmatter_end, len(lines)):
        if i in in_fence_lines or i in html_comment_lines:
            continue
        m = ATX_HEADING_RE.match(clean_lines[i])
        if m is None:
            continue
        level = len(m.group(1))
        raw_text = (m.group(2) or "").strip()
        base_slug = github_slug(raw_text)
        count = slug_counts.get(base_slug, 0)
        slug = base_slug if count == 0 else f"{base_slug}-{count}"
        slug_counts[base_slug] = count + 1
        headings.append(Heading(line_idx=i, level=level, raw_text=raw_text, slug=slug))

    return ParsedDoc(
        has_bom=has_bom,
        has_crlf=has_crlf,
        has_missing_trailing_lf=has_missing_trailing_lf,
        has_extra_trailing_lf=has_extra_trailing_lf,
        text=text,
        lines=lines,
        frontmatter_end=frontmatter_end,
        fences=fences,
        in_fence_lines=in_fence_lines,
        html_comment_lines=html_comment_lines,
        clean_lines=clean_lines,
        headings=headings,
        table_lines=table_lines,
    )


def _is_md041_exempt(rel_path: str) -> bool:
    p = to_posix(rel_path)
    base = p.rsplit("/", 1)[-1]
    if base == "CLAUDE.md":
        return True
    if (
        p.startswith("shared/rules/")
        or "/shared/rules/" in p
        or p.startswith(".claude/rules/")
        or "/.claude/rules/" in p
    ) and p.endswith(".md"):
        return True
    if (p.startswith(".cursor/rules/") or "/.cursor/rules/" in p) and p.endswith(".mdc"):
        return True
    return False


def _is_blank_for_fence(line: str, bq_depth: int) -> bool:
    if line.strip() == "":
        return True
    if bq_depth > 0:
        stripped = BLOCKQUOTE_PREFIX_RE.sub("", line, count=1)
        if stripped.strip() == "":
            return True
    return False


def _is_emphasis_only_heading(text: str) -> bool:
    s = text.strip()
    inner: str | None = None
    if s.startswith("**") and s.endswith("**") and len(s) > 4 and "**" not in s[2:-2]:
        inner = s[2:-2]
    elif s.startswith("__") and s.endswith("__") and len(s) > 4 and "__" not in s[2:-2]:
        inner = s[2:-2]
    elif (
        s.startswith("*")
        and s.endswith("*")
        and not s.startswith("**")
        and len(s) > 2
        and "*" not in s[1:-1]
    ):
        inner = s[1:-1]
    elif (
        s.startswith("_")
        and s.endswith("_")
        and not s.startswith("__")
        and len(s) > 2
        and "_" not in s[1:-1]
    ):
        inner = s[1:-1]
    if inner is None:
        return False
    inner_s = inner.strip()
    if not inner_s:
        return False
    return inner_s[-1] not in ".,;:!?\u3002\uff0c\uff1b\uff1a\uff01\uff1f"


def _utf16_len(text: str) -> int:
    """Return the length of text in UTF-16 code units (JavaScript String.length)."""
    return len(text.encode("utf-16-le")) // 2


def check_file_encoding_and_eol(rel_path: str, doc: ParsedDoc) -> list[Finding]:
    """Enforce UTF-8 without BOM and LF line endings (not covered by markdownlint MD047)."""
    findings: list[Finding] = []
    if doc.has_bom:
        findings.append(
            Finding(rel_path, 1, "ERROR", "MD047", "File contains UTF-8 BOM; remove BOM")
        )
    if doc.has_crlf:
        findings.append(
            Finding(rel_path, 1, "ERROR", "MD047", "File contains CRLF/CR line endings; use LF")
        )
    return findings


def check_core_markdown(rel_path: str, doc: ParsedDoc) -> tuple[list[Finding], set[int]]:
    """Run built-in core MD* rules. Returns (findings, tab_line_indices)."""
    findings: list[Finding] = []
    tab_lines: set[int] = set()

    # MD047: BOM, CRLF, and single trailing LF.
    findings.extend(check_file_encoding_and_eol(rel_path, doc))
    if doc.has_missing_trailing_lf:
        findings.append(
            Finding(
                rel_path,
                max(1, len(doc.lines)),
                "ERROR",
                "MD047",
                "File should end with a single LF newline",
            )
        )
    if doc.has_extra_trailing_lf:
        findings.append(
            Finding(
                rel_path,
                max(1, len(doc.lines)),
                "ERROR",
                "MD047",
                "File should end with a single trailing LF newline (found multiple)",
            )
        )

    # MD009 (trailing spaces) and MD010 (hard tabs) across all lines.
    for i, line in enumerate(doc.lines):
        if "\t" in line:
            tab_lines.add(i)
            findings.append(Finding(rel_path, i + 1, "ERROR", "MD010", "Hard tabs are not allowed"))
        if line.endswith(" "):
            findings.append(
                Finding(rel_path, i + 1, "ERROR", "MD009", "Trailing spaces are not allowed")
            )

    # MD012: multiple consecutive blank lines outside fences & frontmatter.
    blank_run = 0
    for i in range(doc.frontmatter_end, len(doc.lines)):
        if i in doc.in_fence_lines:
            blank_run = 0
            continue
        if doc.lines[i].strip() == "":
            blank_run += 1
            if blank_run >= 2:
                findings.append(
                    Finding(rel_path, i + 1, "ERROR", "MD012", "Multiple consecutive blank lines")
                )
        else:
            blank_run = 0

    # MD013: 80-col line length (strict: false, stern: false; skips tables, fences, frontmatter).
    # Same test as markdownlint v0.42 md013.mjs: the last run of non-whitespace may
    # cross the limit only when it starts within it, so it is cut to one character
    # before measuring. Lengths are UTF-16 code units, as JavaScript counts them.
    # Tables are GFM tables only (_md013_table_lines), not every line with a pipe.
    # HTML comment lines are checked: markdownlint checks them too.
    md013_tables = _md013_table_lines(doc)
    for i in range(doc.frontmatter_end, len(doc.lines)):
        if i in doc.in_fence_lines or i in md013_tables:
            continue
        line = doc.lines[i]
        relaxed = MD013_LAST_RUN_RE.sub("#", line, count=1)
        if _utf16_len(relaxed) > LINE_LENGTH_LIMIT:
            findings.append(
                Finding(
                    rel_path,
                    i + 1,
                    "ERROR",
                    "MD013",
                    f"Line length {_utf16_len(line)} exceeds {LINE_LENGTH_LIMIT} columns",
                )
            )

    # Headings: MD001, MD022, MD024 (siblings_only), MD025.
    heading_by_line = {h.line_idx: h for h in doc.headings}
    prev_level: int | None = None
    h1_count = 0
    siblings: dict[int, set[str]] = {}
    for h in doc.headings:
        if prev_level is not None and h.level > prev_level + 1:
            findings.append(
                Finding(
                    rel_path,
                    h.line_idx + 1,
                    "ERROR",
                    "MD001",
                    f"Heading level skipped from H{prev_level} to H{h.level}",
                )
            )
        prev_level = h.level

        if h.level == 1:
            h1_count += 1
            if h1_count > 1:
                findings.append(
                    Finding(
                        rel_path,
                        h.line_idx + 1,
                        "ERROR",
                        "MD025",
                        "Multiple top-level H1 headings in the same document",
                    )
                )

        for lvl in [k for k in siblings if k > h.level]:
            del siblings[lvl]
        norm = h.raw_text.strip().lower()
        lvl_set = siblings.setdefault(h.level, set())
        if norm in lvl_set:
            findings.append(
                Finding(
                    rel_path,
                    h.line_idx + 1,
                    "ERROR",
                    "MD024",
                    f"Duplicate sibling heading '{h.raw_text.strip()}'",
                )
            )
        else:
            lvl_set.add(norm)

        if h.line_idx > doc.frontmatter_end and doc.lines[h.line_idx - 1].strip() != "":
            findings.append(
                Finding(
                    rel_path,
                    h.line_idx + 1,
                    "ERROR",
                    "MD022",
                    "Headings should be surrounded by blank lines (missing blank line above)",
                )
            )
        if h.line_idx + 1 < len(doc.lines) and doc.lines[h.line_idx + 1].strip() != "":
            findings.append(
                Finding(
                    rel_path,
                    h.line_idx + 1,
                    "ERROR",
                    "MD022",
                    "Headings should be surrounded by blank lines (missing blank line below)",
                )
            )

    # MD041: First non-blank, non-comment line after frontmatter must be H1 (unless exempt).
    if not _is_md041_exempt(rel_path):
        for i in range(doc.frontmatter_end, len(doc.lines)):
            if i in doc.html_comment_lines:
                continue
            if doc.clean_lines[i].strip() == "":
                continue
            first_h = heading_by_line.get(i)
            if first_h is None or first_h.level != 1:
                findings.append(
                    Finding(
                        rel_path,
                        i + 1,
                        "ERROR",
                        "MD041",
                        "First line in a file should be a top-level H1 heading",
                    )
                )
            break

    # MD031 (blanks around fences) and MD040 (fenced code language).
    for fence in doc.fences:
        if not fence.lang:
            findings.append(
                Finding(
                    rel_path,
                    fence.open_idx + 1,
                    "ERROR",
                    "MD040",
                    "Fenced code blocks should have a language specified",
                )
            )
        if fence.open_idx > doc.frontmatter_end and not _is_blank_for_fence(
            doc.lines[fence.open_idx - 1], fence.bq_depth
        ):
            findings.append(
                Finding(
                    rel_path,
                    fence.open_idx + 1,
                    "ERROR",
                    "MD031",
                    "Fenced code blocks should be surrounded by blank lines (missing blank line above)",
                )
            )
        if fence.close_idx is None:
            findings.append(
                Finding(
                    rel_path,
                    fence.open_idx + 1,
                    "ERROR",
                    "MD031",
                    "Unclosed fenced code block",
                )
            )
        elif fence.close_idx + 1 < len(doc.lines) and not _is_blank_for_fence(
            doc.lines[fence.close_idx + 1], fence.bq_depth
        ):
            findings.append(
                Finding(
                    rel_path,
                    fence.close_idx + 1,
                    "ERROR",
                    "MD031",
                    "Fenced code blocks should be surrounded by blank lines (missing blank line below)",
                )
            )

    # MD004 (unordered list marker '-') and MD032 (blanks around lists) and MD036 (emphasis as heading).
    in_list = False
    list_lines: set[int] = set()
    for i in range(doc.frontmatter_end, len(doc.lines)):
        if i in doc.in_fence_lines:
            in_list = False
            continue
        if i in doc.html_comment_lines:
            continue
        raw = doc.clean_lines[i]
        stripped = raw.strip()
        if stripped == "":
            in_list = False
            continue

        if THEMATIC_BREAK_RE.match(raw):
            if in_list:
                findings.append(
                    Finding(
                        rel_path,
                        i,
                        "ERROR",
                        "MD032",
                        "Lists should be surrounded by blank lines (missing blank line after list)",
                    )
                )
                in_list = False
            continue

        if raw.lstrip().startswith(">"):
            unquoted = BLOCKQUOTE_PREFIX_RE.sub("", raw, count=1)
            if not THEMATIC_BREAK_RE.match(unquoted):
                bq_ul = BQ_UL_ITEM_RE.match(raw)
                if bq_ul is not None and bq_ul.group(1) in ("*", "+"):
                    findings.append(
                        Finding(
                            rel_path,
                            i + 1,
                            "ERROR",
                            "MD004",
                            f"Unordered list style; expected '-', found '{bq_ul.group(1)}'",
                        )
                    )
            if in_list:
                findings.append(
                    Finding(
                        rel_path,
                        i,
                        "ERROR",
                        "MD032",
                        "Lists should be surrounded by blank lines (missing blank line after list)",
                    )
                )
                in_list = False
            continue

        ul_m = UL_ITEM_RE.match(raw)
        ol_m = OL_ITEM_RE.match(raw)
        if ul_m is not None or ol_m is not None:
            list_lines.add(i)
            if ul_m is not None and ul_m.group(2) in ("*", "+"):
                findings.append(
                    Finding(
                        rel_path,
                        i + 1,
                        "ERROR",
                        "MD004",
                        f"Unordered list style; expected '-', found '{ul_m.group(2)}'",
                    )
                )
            if not in_list:
                if i > doc.frontmatter_end and doc.lines[i - 1].strip() != "":
                    findings.append(
                        Finding(
                            rel_path,
                            i + 1,
                            "ERROR",
                            "MD032",
                            "Lists should be surrounded by blank lines (missing blank line above)",
                        )
                    )
                in_list = True
            continue

        if in_list:
            if (
                raw.startswith((" ", "\t"))
                and i not in heading_by_line
                and i not in doc.table_lines
            ):
                list_lines.add(i)
            else:
                findings.append(
                    Finding(
                        rel_path,
                        i,
                        "ERROR",
                        "MD032",
                        "Lists should be surrounded by blank lines (missing blank line after list)",
                    )
                )
                in_list = False

    # MD036: standalone emphasis line used instead of a heading.
    for i in range(doc.frontmatter_end, len(doc.lines)):
        if (
            i in doc.in_fence_lines
            or i in doc.html_comment_lines
            or i in doc.table_lines
            or i in heading_by_line
            or i in list_lines
        ):
            continue
        raw = doc.clean_lines[i]
        stripped = raw.strip()
        if not stripped or stripped.startswith(">") or THEMATIC_BREAK_RE.match(raw):
            continue
        prev_blank = (i == doc.frontmatter_end) or (doc.lines[i - 1].strip() == "")
        next_blank = (i == len(doc.lines) - 1) or (doc.lines[i + 1].strip() == "")
        if prev_blank and next_blank and _is_emphasis_only_heading(stripped):
            findings.append(
                Finding(
                    rel_path,
                    i + 1,
                    "ERROR",
                    "MD036",
                    "Emphasis used instead of a heading",
                )
            )

    return findings, tab_lines


def _extract_inline_links(line: str) -> list[str]:
    """Extract raw link destinations from inline [label](dest) syntax outside code spans."""
    masked = mask_code_spans(line)
    n = len(masked)
    targets: list[str] = []
    i = 0
    while i < n:
        if masked[i] != "[":
            i += 1
            continue
        # Skip image links ![alt](target) and escaped \[.
        if i > 0 and masked[i - 1] in ("!", "\\"):
            i += 1
            continue
        # Find matching ']'.
        depth = 1
        j = i + 1
        while j < n and depth > 0:
            if masked[j] == "\\" and j + 1 < n:
                j += 2
                continue
            if masked[j] == "[":
                depth += 1
            elif masked[j] == "]":
                depth -= 1
            j += 1
        if depth != 0 or j >= n or masked[j] != "(":
            i += 1
            continue
        # Scan balanced '(...)' destination.
        k = j + 1
        pdepth = 1
        in_angle = False
        while k < n and pdepth > 0:
            ch = masked[k]
            if ch == "\\" and k + 1 < n:
                k += 2
                continue
            if ch == "<" and k == j + 1:
                in_angle = True
            elif ch == ">" and in_angle:
                in_angle = False
            elif not in_angle:
                if ch == "(":
                    pdepth += 1
                elif ch == ")":
                    pdepth -= 1
            k += 1
        if pdepth == 0:
            targets.append(line[j + 1 : k - 1])
            i = k
        else:
            i += 1
    return targets


def _parse_link_dest(raw_dest: str) -> str:
    s = raw_dest.strip()
    if not s:
        return ""
    if s.startswith("<"):
        end = s.find(">")
        if end != -1:
            return s[1:end].strip()
    return s.split()[0]


def _get_file_slugs(target: Path, cache: dict[Path, set[str]]) -> set[str]:
    key = target.resolve()
    if key in cache:
        return cache[key]
    try:
        parsed = parse_document(key.read_bytes())
    except (OSError, UnicodeDecodeError):
        cache[key] = set()
        return cache[key]
    slugs = {h.slug.lower() for h in parsed.headings}
    cache[key] = slugs
    return slugs


def check_links_and_anchors(
    file_path: Path,
    rel_path: str,
    doc: ParsedDoc,
    root: Path,
    slug_cache: dict[Path, set[str]],
) -> list[Finding]:
    """Verify relative Markdown file links and GitHub-slugified #anchor targets."""
    findings: list[Finding] = []
    self_slugs = {h.slug.lower() for h in doc.headings}
    slug_cache[file_path.resolve()] = self_slugs

    for i in range(doc.frontmatter_end, len(doc.lines)):
        if i in doc.in_fence_lines or i in doc.html_comment_lines:
            continue
        for raw_dest in _extract_inline_links(doc.clean_lines[i]):
            dest = _parse_link_dest(raw_dest)
            if not dest or dest.startswith("//") or EXTERNAL_SCHEME_RE.match(dest):
                continue
            path_part, sep, anchor_part = dest.partition("#")
            path_part = path_part.split("?", 1)[0]
            path_part = urllib.parse.unquote(path_part)
            anchor_part = urllib.parse.unquote(anchor_part) if sep else ""

            if not path_part:
                if anchor_part and anchor_part.lower() not in self_slugs:
                    findings.append(
                        Finding(
                            rel_path,
                            i + 1,
                            "ERROR",
                            "LINK002",
                            f"Broken heading anchor '#{anchor_part}' in '{rel_path}'",
                        )
                    )
                continue

            if path_part.startswith("/"):
                target = (root / path_part.lstrip("/")).resolve()
            else:
                target = (file_path.parent / path_part).resolve()

            if not target.exists():
                findings.append(
                    Finding(
                        rel_path,
                        i + 1,
                        "ERROR",
                        "LINK001",
                        f"Broken relative link target '{dest}'",
                    )
                )
                continue

            if anchor_part and target.is_file() and target.suffix.lower() in (".md", ".mdc"):
                target_slugs = _get_file_slugs(target, slug_cache)
                if anchor_part.lower() not in target_slugs:
                    findings.append(
                        Finding(
                            rel_path,
                            i + 1,
                            "ERROR",
                            "LINK002",
                            f"Broken heading anchor '#{anchor_part}' in '{path_part}'",
                        )
                    )

    return findings


def load_vendored_skills(root: Path) -> set[str]:
    """Load vendored skill directory names from scripts/vendored-skills.json if present."""
    manifest = root / "scripts" / "vendored-skills.json"
    if not manifest.is_file():
        return set()
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(
            f"check-markdown: failed to parse scripts/vendored-skills.json: {exc}",
            file=sys.stderr,
        )
        raise SystemExit(2) from exc

    skills: set[str] = set()
    sources = data.get("sources", []) if isinstance(data, dict) else []
    if isinstance(sources, list):
        for src in sources:
            if not isinstance(src, dict):
                continue
            names = src.get("skills", [])
            if isinstance(names, list):
                for name in names:
                    if isinstance(name, str) and name.strip():
                        skills.add(name.strip())
    return skills


def _is_vendored_skill_path(rel_under_root: str | None, vendored_skills: set[str]) -> bool:
    if not rel_under_root or not vendored_skills:
        return False
    p = to_posix(rel_under_root)
    for skill in vendored_skills:
        if p == f"shared/skills/{skill}" or p.startswith(f"shared/skills/{skill}/"):
            return True
    return False


def _is_auto_scan_exempt(rel_under_root: str, vendored_skills: set[str]) -> bool:
    p = to_posix(rel_under_root)
    if p in AUTO_SCAN_EXEMPT_EXACT:
        return True
    return _is_vendored_skill_path(p, vendored_skills)


def _is_intent_exempt(rel_under_root: str | None, vendored_skills: set[str]) -> bool:
    if rel_under_root is None:
        return False
    p = to_posix(rel_under_root)
    if p in INTENT_EXEMPT_EXACT:
        return True
    if p.startswith(INTENT_EXEMPT_PREFIXES):
        return True
    parts = p.split("/")
    if any(part in IGNORED_DIRS for part in parts[:-1]):
        return True
    return _is_vendored_skill_path(p, vendored_skills)


def check_intent(
    rel_path: str,
    rel_under_root: str | None,
    doc: ParsedDoc,
    vendored_skills: set[str],
    strict: bool,
) -> list[Finding]:
    """Validate file-level Intent structure per shared/skills/intent-writing/references/shape.md."""
    if _is_intent_exempt(rel_under_root, vendored_skills):
        return []

    legacy_sev = "ERROR" if strict else "WARN"

    def _find_legacy_inline(start_idx: int, end_idx: int) -> int | None:
        for idx in range(start_idx, end_idx):
            if idx in doc.in_fence_lines or idx in doc.html_comment_lines:
                continue
            if LEGACY_INTENT_RE.search(doc.clean_lines[idx]):
                return idx
        return None

    if not doc.headings:
        legacy_idx = _find_legacy_inline(doc.frontmatter_end, len(doc.lines))
        if legacy_idx is not None:
            return [
                Finding(
                    rel_path,
                    legacy_idx + 1,
                    legacy_sev,
                    "INTENT002",
                    "Legacy inline **Intent**: block; migrate to heading shape per shape.md",
                )
            ]
        return [
            Finding(
                rel_path,
                1,
                "ERROR",
                "INTENT001",
                "Missing file-level Intent block (expected '## Intent' or '### Intent' per shape.md)",
            )
        ]

    title = doc.headings[0]
    if title.raw_text.strip().lower() == "intent":
        # Document starts directly with an Intent heading (no separate document title).
        # Evaluate its Purpose/Scope/Audience subheadings directly rather than demanding
        # a nested Intent heading beneath it.
        intent_pos = 0
        intent_h = title
        expected_sub_level = intent_h.level + 1
    else:
        expected_level = title.level + 1
        expected_sub_level = expected_level + 1

        first_sub_end = doc.headings[1].line_idx if len(doc.headings) > 1 else len(doc.lines)
        early_legacy = _find_legacy_inline(title.line_idx + 1, first_sub_end)

        intent_pos = None
        for idx, h in enumerate(doc.headings[1:], start=1):
            if h.raw_text.strip().lower() == "intent":
                intent_pos = idx
                break

        if early_legacy is not None and (intent_pos is None or intent_pos > 1):
            return [
                Finding(
                    rel_path,
                    early_legacy + 1,
                    legacy_sev,
                    "INTENT002",
                    "Legacy inline **Intent**: block; migrate to heading shape per shape.md",
                )
            ]

        if intent_pos is None:
            return [
                Finding(
                    rel_path,
                    title.line_idx + 1,
                    "ERROR",
                    "INTENT001",
                    (
                        f"Missing file-level Intent block (expected "
                        f"'{'#' * expected_level} Intent' with Purpose/Scope/Audience subheadings)"
                    ),
                )
            ]

        intent_h = doc.headings[intent_pos]
        if intent_h.level != expected_level:
            return [
                Finding(
                    rel_path,
                    intent_h.line_idx + 1,
                    "ERROR",
                    "INTENT004",
                    (
                        f"Intent heading level mismatch: expected '{'#' * expected_level} Intent' "
                        f"under '{'#' * title.level}' title, found '{'#' * intent_h.level} Intent'"
                    ),
                )
            ]

    # Collect section boundary and child subheadings under Intent.
    section_end = len(doc.lines)
    subheadings: list[Heading] = []
    for h in doc.headings[intent_pos + 1 :]:
        if h.level <= intent_h.level:
            section_end = h.line_idx
            break
        if h.level == expected_sub_level:
            subheadings.append(h)

    if not subheadings:
        body_text = "\n".join(
            doc.clean_lines[i]
            for i in range(intent_h.line_idx + 1, section_end)
            if i not in doc.in_fence_lines and i not in doc.html_comment_lines
        )
        if INLINE_INTENT_SLOTS_RE.search(body_text):
            return [
                Finding(
                    rel_path,
                    intent_h.line_idx + 1,
                    legacy_sev,
                    "INTENT002",
                    (
                        "Legacy inline bold Intent block inside Intent heading; "
                        f"migrate to '{'#' * expected_sub_level} Purpose/Scope/Audience' subheadings"
                    ),
                )
            ]

    sub_map: dict[str, Heading] = {}
    for sh in subheadings:
        key = sh.raw_text.strip().lower()
        if key == "intent scope":
            key = "scope"
        sub_map.setdefault(key, sh)

    required = ("purpose", "scope", "audience")
    missing = [name.capitalize() for name in required if name not in sub_map]
    findings: list[Finding] = []
    if missing:
        findings.append(
            Finding(
                rel_path,
                intent_h.line_idx + 1,
                "ERROR",
                "INTENT003",
                f"Intent block missing required subheading(s): {', '.join(missing)}",
            )
        )

    # Check each present required subheading has non-empty body text.
    all_h_lines = [h.line_idx for h in doc.headings]
    for name in required:
        sh = sub_map.get(name)
        if sh is None:
            continue
        next_line = section_end
        for hl in all_h_lines:
            if hl > sh.line_idx:
                next_line = min(next_line, hl)
                break
        has_content = any(
            doc.clean_lines[i].strip() != ""
            for i in range(sh.line_idx + 1, next_line)
            if i not in doc.in_fence_lines and i not in doc.html_comment_lines
        )
        if not has_content:
            findings.append(
                Finding(
                    rel_path,
                    sh.line_idx + 1,
                    "ERROR",
                    "INTENT005",
                    f"Intent subheading '{sh.raw_text.strip()}' has no content",
                )
            )

    return findings


def check_ascii_diagrams(
    rel_path: str,
    doc: ParsedDoc,
    reported_tab_lines: set[int],
    check_bare_fence: bool,
) -> list[Finding]:
    """Check ASCII diagram fences for language tags, tabs, Unicode box chars, and +---+ alignment."""
    findings: list[Finding] = []

    for fence in doc.fences:
        end_idx = fence.close_idx if fence.close_idx is not None else len(doc.lines)
        body_indices = range(fence.open_idx + 1, end_idx)
        is_diagram = fence.lang.lower() in ("text", "ascii") or any(
            BOX_BORDER_RE.search(doc.lines[i]) for i in body_indices
        )
        if not is_diagram:
            continue

        if check_bare_fence and not fence.lang:
            findings.append(
                Finding(
                    rel_path,
                    fence.open_idx + 1,
                    "ERROR",
                    "MD040",
                    "ASCII diagram fence requires a language tag (e.g. ```text)",
                )
            )

        # Tabs & non-ASCII box characters.
        for i in body_indices:
            line = doc.lines[i]
            if "\t" in line and i not in reported_tab_lines:
                findings.append(
                    Finding(
                        rel_path,
                        i + 1,
                        "ERROR",
                        "MD010",
                        "Hard tab inside ASCII diagram fence",
                    )
                )
            if UNICODE_BOX_RE.search(line):
                findings.append(
                    Finding(
                        rel_path,
                        i + 1,
                        "WARN",
                        "ASCII001",
                        "Non-ASCII box-drawing character in diagram fence; use pure 7-bit ASCII (+ - |)",
                    )
                )

        # Geometric +---+ box border and row alignment checker.
        active_boxes: list[tuple[int, int]] = []  # (left_col, right_col)
        for i in body_indices:
            line = doc.lines[i]
            spans = [(m.start(), m.end() - 1) for m in BOX_BORDER_RE.finditer(line)]
            spans_by_left = {s_l: s_r for s_l, s_r in spans}
            consumed_lefts: set[int] = set()
            next_active: list[tuple[int, int]] = []

            for left, right in active_boxes:
                if left in spans_by_left:
                    s_r = spans_by_left[left]
                    consumed_lefts.add(left)
                    if s_r != right:
                        findings.append(
                            Finding(
                                rel_path,
                                i + 1,
                                "WARN",
                                "ASCII002",
                                (
                                    f"Misaligned ASCII box border: expected right edge at col "
                                    f"{right + 1}, found col {s_r + 1}"
                                ),
                            )
                        )
                    # Continue tracking if this horizontal line is an internal box divider.
                    if i + 1 < end_idx and left < len(doc.lines[i + 1]) and doc.lines[i + 1][left] == "|":
                        next_active.append((left, right))
                elif left < len(line) and line[left] == "|":
                    next_box_left = min(
                        (b_l for b_l, _ in active_boxes if b_l > left),
                        default=len(line),
                    )
                    if not (right < len(line) and line[right] in ("|", "+")):
                        segment = line[left + 1 : next_box_left]
                        rel_pipe = segment.rfind("|")
                        if rel_pipe != -1:
                            actual_right = left + 1 + rel_pipe
                            findings.append(
                                Finding(
                                    rel_path,
                                    i + 1,
                                    "WARN",
                                    "ASCII002",
                                    (
                                        f"Misaligned ASCII box row: expected right border '|' at "
                                        f"col {right + 1}, found col {actual_right + 1}"
                                    ),
                                )
                            )
                        else:
                            findings.append(
                                Finding(
                                    rel_path,
                                    i + 1,
                                    "WARN",
                                    "ASCII002",
                                    f"Misaligned ASCII box row: missing right border '|' at col {right + 1}",
                                )
                            )
                    next_active.append((left, right))
                # Otherwise box closed/open-ended (e.g. arrow junction); stop tracking.

            for s_l, s_r in spans:
                if s_l in consumed_lefts:
                    continue
                if i + 1 < end_idx and s_l < len(doc.lines[i + 1]) and doc.lines[i + 1][s_l] == "|":
                    next_active.append((s_l, s_r))

            active_boxes = sorted(set(next_active), key=lambda b: b[0])

    return findings


def _strip_inline_markdown(raw: str) -> str:
    out = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", raw)
    out = re.sub(r"\[([^\]]+)\]\[[^\]]*\]", r"\1", out)
    out = re.sub(r"`+([^`]+)`+", r"\1", out)
    out = re.sub(r"(\*\*|__|\*|_)", "", out)
    return out


def _tokenize_words(sentence: str) -> list[str]:
    plain = _strip_inline_markdown(sentence)
    return [w.lower() for w in WORD_TOKEN_RE.findall(plain)]


def _extract_prose_blocks(doc: ParsedDoc) -> list[tuple[str, list[int]]]:
    blocks: list[tuple[str, list[int]]] = []
    curr_chars: list[str] = []
    curr_lines: list[int] = []

    def flush() -> None:
        text = "".join(curr_chars)
        if text.strip():
            blocks.append((text, list(curr_lines)))
        curr_chars.clear()
        curr_lines.clear()

    def append_segment(segment: str, line_no: int) -> None:
        trimmed = segment.strip()
        if not trimmed:
            return
        if curr_chars:
            curr_chars.append(" ")
            curr_lines.append(line_no)
        for ch in trimmed:
            curr_chars.append(ch)
            curr_lines.append(line_no)

    for i in range(doc.frontmatter_end, len(doc.lines)):
        line_no = i + 1
        if i in doc.in_fence_lines:
            flush()
            continue
        if i in doc.html_comment_lines:
            continue
        raw = doc.clean_lines[i]
        stripped = raw.strip()
        if not stripped or THEMATIC_BREAK_RE.match(raw):
            flush()
            continue

        hm = ATX_HEADING_RE.match(raw)
        if hm is not None:
            flush()
            append_segment(hm.group(2) or "", line_no)
            flush()
            continue

        if _is_table_sep(raw):
            flush()
            continue

        if stripped.startswith("|"):
            flush()
            inner = stripped[1:] if stripped.startswith("|") else stripped
            if inner.endswith("|"):
                inner = inner[:-1]
            for cell in inner.split("|"):
                append_segment(cell, line_no)
                flush()
            continue

        unquoted = BLOCKQUOTE_PREFIX_RE.sub("", raw, count=1)
        ul_m = UL_ITEM_RE.match(unquoted)
        ol_m = OL_ITEM_RE.match(unquoted)
        if ul_m is not None:
            flush()
            append_segment(ul_m.group(4), line_no)
            continue
        if ol_m is not None:
            flush()
            append_segment(ol_m.group(4), line_no)
            continue

        append_segment(unquoted, line_no)

    flush()
    return blocks


def extract_sentences(doc: ParsedDoc) -> list[ExtractedSentence]:
    """Extract all prose sentences with >= MIN_DUPE_WORDS words from a ParsedDoc."""
    sentences: list[ExtractedSentence] = []
    for text, line_of_char in _extract_prose_blocks(doc):
        start = 0
        n = len(text)

        def push_slice(from_idx: int, to_idx: int) -> None:
            s = from_idx
            e = to_idx
            while s < e and text[s].isspace():
                s += 1
            while e > s and text[e - 1].isspace():
                e -= 1
            if s >= e:
                return
            chunk = text[s:e]
            words = _tokenize_words(chunk)
            if len(words) < MIN_DUPE_WORDS:
                return
            sentences.append(
                ExtractedSentence(
                    line=line_of_char[s] if s < len(line_of_char) else 1,
                    text=chunk,
                    normalized=" ".join(words),
                    word_count=len(words),
                )
            )

        i = 0
        while i < n:
            ch = text[i]
            if ch not in (".", "!", "?"):
                i += 1
                continue
            next_ch = text[i + 1] if i + 1 < n else None
            end_pos = i + 1
            while end_pos < n and text[end_pos] in ('"', "'", ")", "]", "*", "_"):
                end_pos += 1
            at_end = end_pos >= n
            followed_by_space = (not at_end) and text[end_pos].isspace()
            if not at_end and not followed_by_space:
                i += 1
                continue
            if ch == "." and next_ch is not None and next_ch.isspace():
                before = text[start:i]
                if NON_SENTENCE_ABBREV_RE.search(before):
                    i += 1
                    continue
            push_slice(start, end_pos)
            start = end_pos
            i = end_pos

        if start < n:
            push_slice(start, n)

    return sentences


def walk_markdown_files(
    root: Path,
    vendored_skills: set[str] | None = None,
) -> list[Path]:
    """Walk non-ignored Markdown files under root, skipping IGNORED_DIRS, vendored skills, RELEASE_NOTES.md, and macOS metadata."""
    vskills = vendored_skills or set()
    results: list[Path] = []

    def visit(cur_dir: Path) -> None:
        try:
            entries = sorted(cur_dir.iterdir(), key=lambda p: p.name)
        except OSError:
            return
        for entry in entries:
            if is_macos_metadata(entry.name):
                continue
            if entry.is_symlink():
                continue
            if entry.is_dir():
                if entry.name in IGNORED_DIRS:
                    continue
                visit(entry)
            elif entry.is_file() and entry.name.lower().endswith(".md"):
                rel = entry.relative_to(root).as_posix()
                if _is_auto_scan_exempt(rel, vskills):
                    continue
                results.append(entry)

    visit(root)
    return results


def is_dupes_exempt(rel_under_root: str | None, vendored_skills: set[str]) -> bool:
    if rel_under_root is None:
        return False
    p = to_posix(rel_under_root)
    if p in DUPES_EXEMPT_EXACT:
        return True
    if p.startswith(DUPES_EXEMPT_PREFIXES):
        return True
    if p.startswith(".cursor/rules/") and p.endswith(".mdc"):
        return True
    parts = p.split("/")
    if any(part in IGNORED_DIRS for part in parts[:-1]):
        return True
    return _is_vendored_skill_path(p, vendored_skills)


def check_dupes(
    root: Path,
    vendored_skills: set[str],
    target_rel_filter: set[str] | None,
    extra_target_files: Iterable[Path] = (),
) -> tuple[list[Finding], int]:
    """Detect 12+ word prose sentences duplicated across >=2 non-exempt Markdown files."""
    corpus_paths: dict[str, Path] = {}
    for p in walk_markdown_files(root, vendored_skills=vendored_skills):
        rel = display_rel(p, root)
        if is_dupes_exempt(rel, vendored_skills):
            continue
        corpus_paths[rel] = p

    for p in extra_target_files:
        rel_u = is_under_root(p, root)
        if is_dupes_exempt(rel_u, vendored_skills):
            continue
        rel = display_rel(p, root)
        corpus_paths.setdefault(rel, p)

    by_norm: dict[str, tuple[str, int, list[tuple[str, int]]]] = {}
    for rel in sorted(corpus_paths):
        path = corpus_paths[rel]
        try:
            doc = parse_document(path.read_bytes())
        except (OSError, UnicodeDecodeError):
            continue
        seen_in_file: set[str] = set()
        for sent in extract_sentences(doc):
            if sent.normalized in seen_in_file:
                continue
            seen_in_file.add(sent.normalized)
            entry = by_norm.get(sent.normalized)
            if entry is None:
                by_norm[sent.normalized] = (sent.text, sent.word_count, [(rel, sent.line)])
            else:
                entry[2].append((rel, sent.line))

    findings: list[Finding] = []
    for _norm, (sample, word_count, locs) in by_norm.items():
        unique_files = {f for f, _ in locs}
        if len(unique_files) < 2:
            continue
        if target_rel_filter is not None and not (unique_files & target_rel_filter):
            continue
        locs_sorted = sorted(locs, key=lambda x: (x[0], x[1]))
        loc_str = ", ".join(f"{f}:{ln}" for f, ln in locs_sorted)
        snippet = sample if len(sample) <= 100 else sample[:97] + "..."
        first_file, first_line = locs_sorted[0]
        if target_rel_filter is not None:
            for f, ln in locs_sorted:
                if f in target_rel_filter:
                    first_file, first_line = f, ln
                    break
        findings.append(
            Finding(
                first_file,
                first_line,
                "ERROR",
                "DUPE001",
                f'Duplicate prose sentence ({word_count} words) in {loc_str}: "{snippet}"',
            )
        )

    return findings, len(corpus_paths)


def _sentence_start_indices(masked: str) -> list[int]:
    starts = [0]
    seg_start = 0
    n = len(masked)
    i = 0
    while i < n:
        ch = masked[i]
        if ch not in (".", "!", "?"):
            i += 1
            continue
        end_pos = i + 1
        while end_pos < n and masked[end_pos] in (")", "]", "*", "_"):
            end_pos += 1
        if end_pos >= n or not masked[end_pos].isspace():
            i += 1
            continue
        if ch == ".":
            before = masked[seg_start:i]
            if NON_SENTENCE_ABBREV_RE.search(before):
                i += 1
                continue
        next_start = end_pos
        while next_start < n and masked[next_start].isspace():
            next_start += 1
        if next_start < n:
            starts.append(next_start)
            seg_start = next_start
        i = end_pos
    return starts


def check_instructions(rel_path: str, doc: ParsedDoc) -> list[Finding]:
    """Advisory (WARN-only) check for uppercase booster words and negated openings."""
    findings: list[Finding] = []
    # Logical blocks: (text, line_of_char, is_heading, is_list_item)
    blocks: list[tuple[str, list[int], bool, bool]] = []
    curr_chars: list[str] = []
    curr_lines: list[int] = []
    curr_is_heading = False
    curr_is_list = False

    def flush() -> None:
        nonlocal curr_is_heading, curr_is_list
        text = "".join(curr_chars)
        if text.strip():
            blocks.append((text, list(curr_lines), curr_is_heading, curr_is_list))
        curr_chars.clear()
        curr_lines.clear()
        curr_is_heading = False
        curr_is_list = False

    def append_segment(segment: str, line_no: int) -> None:
        trimmed = segment.strip()
        if not trimmed:
            return
        if curr_chars:
            curr_chars.append(" ")
            curr_lines.append(line_no)
        for ch in trimmed:
            curr_chars.append(ch)
            curr_lines.append(line_no)

    in_exempt_section = False
    in_exempt_table = False

    for i in range(doc.frontmatter_end, len(doc.lines)):
        line_no = i + 1
        if i in doc.in_fence_lines:
            flush()
            in_exempt_table = False
            continue
        if i in doc.html_comment_lines:
            continue
        raw = doc.clean_lines[i]
        stripped = raw.strip()

        # Skip blockquotes.
        if stripped.startswith(">"):
            flush()
            in_exempt_table = False
            continue

        if not stripped or THEMATIC_BREAK_RE.match(raw):
            flush()
            in_exempt_table = False
            continue

        hm = ATX_HEADING_RE.match(raw)
        if hm is not None:
            flush()
            in_exempt_table = False
            heading_text = (hm.group(2) or "").strip()
            in_exempt_section = bool(EXEMPT_TABLE_HEADING_RE.search(heading_text))
            curr_is_heading = True
            append_segment(heading_text, line_no)
            flush()
            continue

        if _is_table_sep(raw):
            flush()
            continue

        if stripped.startswith("|") or i in doc.table_lines:
            flush()
            inner = stripped[1:] if stripped.startswith("|") else stripped
            if inner.endswith("|"):
                inner = inner[:-1]
            cells = [c.strip() for c in inner.split("|")]
            if (
                i + 1 < len(doc.lines)
                and _is_table_sep(doc.clean_lines[i + 1])
                and any(EXEMPT_TABLE_HEADER_RE.search(c) for c in cells)
            ):
                in_exempt_table = True
            if in_exempt_section or in_exempt_table:
                continue
            for cell in cells:
                append_segment(cell, line_no)
                flush()
            continue

        in_exempt_table = False
        ul_m = UL_ITEM_RE.match(raw)
        ol_m = OL_ITEM_RE.match(raw)
        if ul_m is not None:
            flush()
            curr_is_list = True
            append_segment(ul_m.group(4), line_no)
            continue
        if ol_m is not None:
            flush()
            curr_is_list = True
            append_segment(ol_m.group(4), line_no)
            continue

        append_segment(raw, line_no)

    flush()

    for block_text, line_of_char, is_heading, is_list_item in blocks:
        masked = mask_excluded_spans(block_text)

        for m in BOOSTER_RE.finditer(masked):
            word = m.group(1)
            ln = line_of_char[m.start()] if m.start() < len(line_of_char) else 1
            findings.append(
                Finding(
                    rel_path,
                    ln,
                    "WARN",
                    "INSTR001",
                    f'Uppercase booster word "{word}" -- prefer plain prose',
                )
            )

        for raw_start in _sentence_start_indices(masked):
            idx = raw_start
            while idx < len(masked) and (masked[idx].isspace() or masked[idx] in ("*", "_")):
                idx += 1
            if idx >= len(masked):
                continue
            if idx > raw_start:
                skipped_raw = block_text[raw_start:idx].strip()
                if skipped_raw and not re.fullmatch(r"[*_]+", skipped_raw):
                    continue
            neg_m = NEGATED_OPENING_RE.match(masked[idx:])
            if neg_m is None:
                continue
            matched = neg_m.group(0)
            ln = line_of_char[idx] if idx < len(line_of_char) else 1
            surface = "heading" if is_heading else ("list item" if is_list_item and raw_start == 0 else "sentence")
            findings.append(
                Finding(
                    rel_path,
                    ln,
                    "WARN",
                    "INSTR002",
                    f'Negated {surface} opening "{matched}" -- prefer plain positive phrasing',
                )
            )

    return findings


def _run_git(root: Path, args: list[str]) -> subprocess.CompletedProcess[str]:
    try:
        proc = subprocess.run(
            ["git", "-C", str(root), *args],
            capture_output=True,
            check=False,
        )
    except FileNotFoundError as exc:
        print("check-markdown: git not found on PATH", file=sys.stderr)
        raise SystemExit(2) from exc
    return subprocess.CompletedProcess(
        args=proc.args,
        returncode=proc.returncode,
        stdout=proc.stdout.decode("utf-8", errors="replace"),
        stderr=proc.stderr.decode("utf-8", errors="replace"),
    )


def _git_staged_markdown(root: Path, vendored_skills: set[str] | None = None) -> list[Path]:
    proc = _run_git(root, ["diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR", "--"])
    if proc.returncode != 0:
        print(f"check-markdown: git diff --cached failed: {proc.stderr.strip()}", file=sys.stderr)
        raise SystemExit(2)
    return _filter_git_md_paths(root, proc.stdout, vendored_skills=vendored_skills)


def _git_base_markdown(
    root: Path,
    base_ref: str,
    vendored_skills: set[str] | None = None,
) -> list[Path]:
    verify = _run_git(root, ["rev-parse", "--verify", base_ref])
    if verify.returncode != 0:
        print(
            f"check-markdown: invalid --base ref '{base_ref}': {verify.stderr.strip()}",
            file=sys.stderr,
        )
        raise SystemExit(2)

    mb = _run_git(root, ["merge-base", base_ref, "HEAD"])
    diff_target = mb.stdout.strip() if mb.returncode == 0 and mb.stdout.strip() else base_ref
    proc = _run_git(root, ["diff", "--name-only", "-z", "--diff-filter=ACMR", diff_target, "--"])
    if proc.returncode != 0:
        print(f"check-markdown: git diff against '{base_ref}' failed: {proc.stderr.strip()}", file=sys.stderr)
        raise SystemExit(2)
    return _filter_git_md_paths(root, proc.stdout, vendored_skills=vendored_skills)


def _filter_git_md_paths(
    root: Path,
    nul_stdout: str,
    vendored_skills: set[str] | None = None,
) -> list[Path]:
    vskills = vendored_skills or set()
    paths: list[Path] = []
    for raw in nul_stdout.split("\x00"):
        if not raw:
            continue
        rel = to_posix(raw)
        parts = rel.split("/")
        if any(is_macos_metadata(part) for part in parts):
            continue
        if any(part in IGNORED_DIRS for part in parts[:-1]):
            continue
        if not rel.lower().endswith(".md"):
            continue
        if _is_auto_scan_exempt(rel, vskills):
            continue
        full = root / Path(*parts)
        if full.is_file():
            paths.append(full)
    return sorted(set(paths))


def check_macos_meta(root: Path) -> list[Finding]:
    """Flag any tracked (or directory, outside git) macOS metadata files (.DS_Store, ._*)."""
    findings: list[Finding] = []
    if (root / ".git").exists():
        proc = _run_git(root, ["ls-files", "-z"])
        if proc.returncode != 0:
            print(f"check-markdown: git ls-files failed: {proc.stderr.strip()}", file=sys.stderr)
            raise SystemExit(2)
        for raw in proc.stdout.split("\x00"):
            if not raw:
                continue
            rel = to_posix(raw)
            parts = rel.split("/")
            if any(is_macos_metadata(part) for part in parts):
                findings.append(
                    Finding(rel, 0, "ERROR", "META001", f"Tracked macOS metadata file: {rel}")
                )
        return findings

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in IGNORED_DIRS]
        for fname in sorted(filenames):
            if is_macos_metadata(fname):
                p = Path(dirpath) / fname
                rel = display_rel(p, root)
                findings.append(
                    Finding(rel, 0, "ERROR", "META001", f"macOS metadata file present: {rel}")
                )
    return findings


def _is_cli2_banner_line(line: str) -> bool:
    return line == "markdownlint-cli2" or line.startswith(CLI2_BANNER_PREFIXES)


def _run_cli2(
    cli2_bin: str,
    root: Path,
    target_files: list[Path],
) -> tuple[list[Finding], dict[str, set[int]]]:
    """Delegate MD* checks to globally installed markdownlint-cli2.

    Returns (findings, reported_md010_lines_by_file).
    """
    repo_cfg = root / ".markdownlint-cli2.jsonc"
    tmp_dir: tempfile.TemporaryDirectory[str] | None = None
    try:
        if repo_cfg.is_file():
            cfg_path = repo_cfg
        else:
            tmp_dir = tempfile.TemporaryDirectory()
            cfg_path = Path(tmp_dir.name) / ".markdownlint-cli2.jsonc"
            cfg_path.write_text(json.dumps(DEFAULT_CLI2_CONFIG, indent=2) + "\n", encoding="utf-8")

        file_args: list[str] = []
        for p in target_files:
            rel_u = is_under_root(p, root)
            file_args.append(f":{rel_u}" if rel_u is not None else str(p.resolve()))

        proc = subprocess.run(
            [cli2_bin, "--config", str(cfg_path), *file_args],
            cwd=str(root),
            capture_output=True,
            check=False,
        )
        stdout = proc.stdout.decode("utf-8", errors="replace")
        stderr = proc.stderr.decode("utf-8", errors="replace")
    except OSError as exc:
        print(f"check-markdown: failed to execute markdownlint-cli2: {exc}", file=sys.stderr)
        raise SystemExit(2) from exc
    finally:
        if tmp_dir is not None:
            tmp_dir.cleanup()

    if proc.returncode >= 2:
        detail = (stderr or stdout).strip()
        print(
            f"check-markdown: markdownlint-cli2 exited {proc.returncode}: {detail}",
            file=sys.stderr,
        )
        raise SystemExit(2)

    parsed: list[Finding] = []
    tab_lines_by_file: dict[str, set[int]] = {}
    non_banner_lines: list[str] = []

    for raw_ln in (*stdout.splitlines(), *stderr.splitlines()):
        ln = raw_ln.strip()
        if not ln or _is_cli2_banner_line(ln):
            continue
        m = CLI2_DIAG_RE.match(ln)
        if m is not None:
            raw_file = m.group("file").lstrip(":")
            raw_posix = to_posix(raw_file)
            raw_p = Path(raw_posix)
            if raw_p.is_absolute():
                norm_file = display_rel(raw_p, root)
            elif re.match(r"^[A-Za-z]:/", raw_posix):
                norm_file = raw_posix
            else:
                norm_file = display_rel(root / raw_p, root)
            line_no = int(m.group("line"))
            sev = "WARN" if (m.group("level") or "").lower() == "warning" else "ERROR"
            rule = m.group("rule")
            msg = (m.group("msg") or m.group("alias") or rule).strip()
            parsed.append(Finding(norm_file, line_no, sev, rule, msg))
            if rule == "MD010" and line_no > 0:
                tab_lines_by_file.setdefault(norm_file, set()).add(line_no - 1)
        else:
            non_banner_lines.append(ln)

    if proc.returncode == 0:
        return [f for f in parsed if f.severity == "WARN"], tab_lines_by_file

    combined = list(parsed)
    combined.extend(
        Finding("<markdownlint-cli2>", 0, "ERROR", "MD_CLI2", ln)
        for ln in non_banner_lines
    )
    if combined:
        return combined, tab_lines_by_file

    return [
        Finding("<markdownlint-cli2>", 0, "ERROR", "MD_CLI2", "markdownlint-cli2 reported lint errors")
    ], tab_lines_by_file


def _resolve_default_root() -> Path:
    cwd = Path.cwd().resolve()
    try:
        proc = subprocess.run(
            ["git", "-C", str(cwd), "rev-parse", "--show-toplevel"],
            capture_output=True,
            check=False,
        )
        if proc.returncode == 0:
            top = proc.stdout.decode("utf-8", errors="replace").strip()
            if top:
                return Path(top).resolve()
    except FileNotFoundError:
        pass
    return cwd


def _resolve_explicit_file(raw: str, root: Path, *, explicit_root: bool = False) -> Path:
    p = Path(raw)
    if p.is_absolute():
        if p.is_file():
            return p.resolve()
        print(f"check-markdown: file not found: {raw}", file=sys.stderr)
        raise SystemExit(2)
    candidates = (root / p, Path.cwd() / p) if explicit_root else (Path.cwd() / p, root / p)
    for cand in candidates:
        if cand.is_file():
            return cand.resolve()
    print(f"check-markdown: file not found: {raw}", file=sys.stderr)
    raise SystemExit(2)


def build_parser() -> argparse.ArgumentParser:
    epilog = (
        "Path resolution & exemptions:\n"
        "  - When --root DIR is explicitly supplied, relative positional files resolve\n"
        "    under DIR first (falling back to CWD only if absent under DIR). When --root\n"
        "    is omitted, relative positional files resolve under CWD first.\n"
        "  - Auto-scan discovery (--staged, --base, --all) skips ignored directories,\n"
        "    vendored upstream skills listed in scripts/vendored-skills.json, and\n"
        "    RELEASE_NOTES.md (append-only historical changelog; also exempt from\n"
        "    INTENT001 and DUPE001, though explicit positional invocation still runs MD*).\n"
        "\n"
        "Examples:\n"
        "  macOS / Linux (bash):\n"
        "    python3 scripts/check-markdown.py --staged --check-intent\n"
        "    python3 scripts/check-markdown.py --base origin/main --check-intent --dupes\n"
        "  Windows (PowerShell):\n"
        "    python scripts/check-markdown.py --staged --check-intent\n"
        "    python scripts/check-markdown.py --base origin/main --check-intent --dupes\n"
    )
    ap = argparse.ArgumentParser(
        prog="check-markdown.py",
        description=(
            "Pure Python 3.10+ stdlib Markdown linter, link/anchor verifier, "
            "intent checker, ASCII diagram auditor, and dupe detector for aitools."
        ),
        epilog=epilog,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument(
        "files",
        nargs="*",
        help=(
            "Explicit Markdown file paths to check (relative paths resolve against --root "
            "first when --root is explicitly given, else CWD first)."
        ),
    )
    ap.add_argument(
        "--staged",
        action="store_true",
        help="Check git staged .md files (skips ignored dirs, vendored skills, RELEASE_NOTES.md).",
    )
    ap.add_argument(
        "--base",
        metavar="REF",
        help="Check .md files changed relative to git REF (skips ignored dirs, vendored skills, RELEASE_NOTES.md).",
    )
    ap.add_argument(
        "--all",
        action="store_true",
        help="Check all non-exempt .md files under --root (implies --dupes).",
    )
    ap.add_argument(
        "--root",
        metavar="DIR",
        help=(
            "Repository/scan root directory (default: git toplevel or CWD). "
            "When explicitly supplied, relative positional files resolve under DIR before CWD."
        ),
    )
    ap.add_argument(
        "--dupes",
        action="store_true",
        help="Check for 12+ word prose sentences duplicated across files.",
    )
    ap.add_argument(
        "--check-intent",
        action="store_true",
        help="Verify file-level Intent block shape (legacy **Intent**: emits WARN).",
    )
    ap.add_argument(
        "--strict-intent",
        action="store_true",
        help="Verify file-level Intent block shape (legacy **Intent**: emits ERROR).",
    )
    ap.add_argument(
        "--instructions",
        action="store_true",
        help="Run advisory (WARN-only) plain-positive instruction prose checks.",
    )
    ap.add_argument(
        "--check-macos-meta",
        action="store_true",
        help="Flag tracked macOS metadata files (.DS_Store, ._*).",
    )
    ap.add_argument(
        "--engine",
        choices=("auto", "python", "cli2"),
        default="auto",
        help="MD* lint engine: auto (use global markdownlint-cli2 if on PATH), python, or cli2.",
    )
    return ap


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    has_file_selector = bool(args.files or args.staged or args.base or args.all)
    if not has_file_selector and not args.dupes and not args.check_macos_meta:
        parser.print_usage(sys.stderr)
        print(
            "check-markdown: specify files or one of --staged, --base REF, --all, --dupes, --check-macos-meta",
            file=sys.stderr,
        )
        return 2

    explicit_root = bool(args.root)
    if args.root:
        root = Path(args.root)
        if not root.is_dir():
            print(f"check-markdown: --root '{args.root}' is not a directory", file=sys.stderr)
            return 2
        root = root.resolve()
    else:
        root = _resolve_default_root()

    cli2_bin = shutil.which("markdownlint-cli2")
    if args.engine == "cli2" and cli2_bin is None:
        print(
            "check-markdown: --engine cli2 requested, but 'markdownlint-cli2' is not on PATH",
            file=sys.stderr,
        )
        return 2
    use_cli2 = (args.engine == "cli2") or (args.engine == "auto" and cli2_bin is not None)

    vendored_skills = load_vendored_skills(root)
    check_intent_enabled = bool(args.check_intent or args.strict_intent)
    strict_intent = bool(args.strict_intent)
    dupes_enabled = bool(args.dupes or args.all)

    # Gather target files.
    target_files: list[Path] = []
    if args.files:
        for raw in args.files:
            target_files.append(_resolve_explicit_file(raw, root, explicit_root=explicit_root))
    if args.staged:
        target_files.extend(_git_staged_markdown(root, vendored_skills=vendored_skills))
    if args.base:
        target_files.extend(_git_base_markdown(root, args.base, vendored_skills=vendored_skills))
    if args.all:
        target_files.extend(walk_markdown_files(root, vendored_skills=vendored_skills))

    # Deduplicate while preserving deterministic order.
    dedup_targets: dict[Path, None] = {}
    for p in target_files:
        dedup_targets[p.resolve()] = None
    targets = list(dedup_targets.keys())

    findings: list[Finding] = []
    slug_cache: dict[Path, set[str]] = {}
    cli2_tabs_by_file: dict[str, set[int]] = {}

    if targets:
        if use_cli2 and cli2_bin is not None:
            cli2_findings, cli2_tabs_by_file = _run_cli2(cli2_bin, root, targets)
            findings.extend(cli2_findings)

        for path in targets:
            rel = display_rel(path, root)
            rel_u = is_under_root(path, root)
            try:
                raw_bytes = path.read_bytes()
                doc = parse_document(raw_bytes)
            except (OSError, UnicodeDecodeError) as exc:
                print(f"check-markdown: cannot read {rel}: {exc}", file=sys.stderr)
                return 2

            if not use_cli2:
                md_findings, reported_tabs = check_core_markdown(rel, doc)
                findings.extend(md_findings)
            else:
                findings.extend(check_file_encoding_and_eol(rel, doc))
                reported_tabs = cli2_tabs_by_file.get(rel, set())

            findings.extend(check_links_and_anchors(path, rel, doc, root, slug_cache))

            if check_intent_enabled:
                findings.extend(
                    check_intent(rel, rel_u, doc, vendored_skills, strict=strict_intent)
                )

            findings.extend(
                check_ascii_diagrams(
                    rel,
                    doc,
                    reported_tab_lines=reported_tabs,
                    check_bare_fence=False,
                )
            )

            if args.instructions:
                findings.extend(check_instructions(rel, doc))

    files_checked_count = len(targets)

    # Cross-file prose duplication check.
    if dupes_enabled:
        if args.all or not has_file_selector:
            dupe_findings, corpus_count = check_dupes(root, vendored_skills, target_rel_filter=None)
            findings.extend(dupe_findings)
            if not has_file_selector:
                files_checked_count = corpus_count
        elif targets:
            target_rels = {display_rel(p, root) for p in targets}
            dupe_findings, _ = check_dupes(
                root,
                vendored_skills,
                target_rel_filter=target_rels,
                extra_target_files=targets,
            )
            findings.extend(dupe_findings)

    # Tracked macOS metadata check.
    if args.check_macos_meta:
        findings.extend(check_macos_meta(root))

    # Deterministic output ordering.
    findings.sort(key=lambda f: (f.file, f.line, 0 if f.severity == "ERROR" else 1, f.rule, f.message))

    errors = [f for f in findings if f.severity == "ERROR"]
    warnings = [f for f in findings if f.severity == "WARN"]

    for f in findings:
        loc = f"{f.file}:{f.line}" if f.line > 0 else f.file
        print(f"[{f.severity}] {loc} {f.rule}: {f.message}")

    print(
        f"check-markdown: {files_checked_count} file(s) checked, "
        f"{len(errors)} error(s), {len(warnings)} warning(s)"
    )
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
