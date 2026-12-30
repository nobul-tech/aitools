#!/usr/bin/env python3
"""check-rule-metadata.py -- verify rule delivery metadata has no conflicting or malformed declarations.

Intent:
    Purpose: Deterministically verify that rule files (by default shared/rules/*.md)
    never declare conflicting Always-On and Conditional delivery metadata simultaneously,
    never have malformed/empty conditional metadata or duplicate delivery keys, and
    never leak Cursor-only or Antigravity-only frontmatter keys into shared/rules/.
    Scope: Pure Python 3.10+ stdlib YAML frontmatter parser and rule metadata validator
    scanning --dirs relative to --root (default: shared/rules), supporting *.md and *.mdc
    while ignoring .DS_Store, ._*, and *.bak.* files. NOT a general Markdown linter
    (scripts/check-markdown.py) or link checker (scripts/check-path-refs.py).
    Audience: Pre-push Step 11 (check-pre-push.sh/.ps1), scripts/build-deploy.sh
    preflight, 3-OS CI workflows, and maintainers editing shared/rules/*.md or other
    rule directories.

Usage:
    macOS / Linux (bash):
        python3 scripts/check-rule-metadata.py --help
        python3 scripts/check-rule-metadata.py --root .
        python3 scripts/check-rule-metadata.py --root . --dirs shared/rules .claude/rules
        python3 scripts/check-rule-metadata.py --root . --quiet

    Windows (PowerShell):
        python scripts/check-rule-metadata.py --help
        python scripts/check-rule-metadata.py --root .
        python scripts/check-rule-metadata.py --root . --dirs shared/rules .claude/rules
        python scripts/check-rule-metadata.py --root . --quiet

Exit status:
    0 = clean (zero conflicts or metadata errors)
    1 = one or more rule metadata conflicts or errors found
    2 = usage or environment error (missing --root, missing target dir, or unreadable file)

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path

OPEN_FENCE_RE = re.compile(r"^---[ \t]*$")
CLOSE_FENCE_RE = re.compile(r"^(?:---|\.\.\.)[ \t]*$")
TOP_KEY_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_-]*)[ \t]*:(?:[ \t]+(.*)|[ \t]*)$")
BLOCK_ITEM_RE = re.compile(r"^[ \t]*-(?:[ \t]+(.*)|[ \t]*)$")

DELIVERY_KEYS: dict[str, str] = {
    "alwaysapply": "alwaysApply",
    "trigger": "trigger",
    "paths": "paths",
    "globs": "globs",
    "delivery": "delivery",
}
DELIVERY_CANONICAL_SET: frozenset[str] = frozenset(DELIVERY_KEYS.values())

SHARED_RULES_FORBIDDEN_KEYS: dict[str, str] = {
    "alwaysApply": "Cursor-only",
    "globs": "Cursor-only",
    "trigger": "Antigravity-only",
}

ALWAYS_ON_TRIGGERS: frozenset[str] = frozenset({"always_on", "always-on"})
CONDITIONAL_TRIGGERS: frozenset[str] = frozenset({"model_decision", "model-decision", "glob"})
ALWAYS_ON_DELIVERIES: frozenset[str] = frozenset({"always-on", "always_on"})
CONDITIONAL_DELIVERIES: frozenset[str] = frozenset({"conditional"})
BLOCK_SCALAR_MARKERS: frozenset[str] = frozenset({"|", ">", "|-", ">-", "|+", ">+"})
YAML_NULL_LITERALS: frozenset[str] = frozenset({"null", "~"})
RULE_SUFFIXES: frozenset[str] = frozenset({".md", ".mdc"})
IGNORED_SUBDIR_NAMES: frozenset[str] = frozenset({".git", "__pycache__"})


@dataclass(frozen=True)
class Finding:
    file: str
    line: int
    code: str
    message: str

    def format(self) -> str:
        return f"{self.file}:{self.line}: {self.code}: {self.message}"


@dataclass(frozen=True)
class FrontmatterEntry:
    key: str
    canonical_key: str
    line: int
    kind: str  # "scalar", "inline_list", "block_list", "multiline_scalar", "empty", "malformed_list"
    scalar: str = ""
    scalar_quoted: bool = False
    items: tuple[tuple[str, bool], ...] = ()


def strip_yaml_comment(text: str) -> str:
    """Strip an unquoted trailing YAML '#' comment and outer horizontal whitespace."""
    quote: str | None = None
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if quote == "'":
            if ch == "'":
                if i + 1 < n and text[i + 1] == "'":
                    i += 2
                    continue
                quote = None
            i += 1
            continue
        if quote == '"':
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                quote = None
            i += 1
            continue
        if ch in ("'", '"'):
            quote = ch
            i += 1
            continue
        if ch == "#" and (i == 0 or text[i - 1] in (" ", "\t")):
            return text[:i].rstrip(" \t")
        i += 1
    return text.strip(" \t")


def unquote_yaml_scalar(text: str) -> tuple[str, bool]:
    """Unquote a single- or double-quoted YAML scalar, returning (value, was_quoted)."""
    s = text.strip(" \t")
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        chars: list[str] = []
        i = 1
        end = len(s) - 1
        while i < end:
            ch = s[i]
            if ch == "\\" and i + 1 < end:
                nxt = s[i + 1]
                escapes = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"'}
                chars.append(escapes.get(nxt, nxt))
                i += 2
                continue
            if ch == '"':
                # Unescaped quote before the end means this is not a single quoted scalar.
                return s, False
            chars.append(ch)
            i += 1
        return "".join(chars), True

    if len(s) >= 2 and s[0] == "'" and s[-1] == "'":
        chars = []
        i = 1
        end = len(s) - 1
        while i < end:
            ch = s[i]
            if ch == "'":
                if i + 1 < end and s[i + 1] == "'":
                    chars.append("'")
                    i += 2
                    continue
                # Unescaped single quote before the end means not a single quoted scalar.
                return s, False
            chars.append(ch)
            i += 1
        return "".join(chars), True

    return s, False


def _flow_list_closed(raw: str) -> bool:
    """Return True if raw starts with '[' and contains a matching unquoted ']'."""
    if not raw.startswith("["):
        return False
    quote: str | None = None
    depth = 0
    i = 0
    n = len(raw)
    while i < n:
        ch = raw[i]
        if quote == "'":
            if ch == "'":
                if i + 1 < n and raw[i + 1] == "'":
                    i += 2
                    continue
                quote = None
            i += 1
            continue
        if quote == '"':
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                quote = None
            i += 1
            continue
        if ch in ("'", '"'):
            quote = ch
        elif ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
            if depth == 0:
                return True
        i += 1
    return False


def parse_flow_list(raw: str) -> tuple[bool, list[tuple[str, bool]]]:
    """Parse a YAML flow list like '["a/**", "b/**"]'. Returns (valid, items)."""
    s = raw.strip(" \t")
    if not s.startswith("["):
        return False, []

    quote: str | None = None
    bracket_depth = 0
    brace_depth = 0
    tokens: list[str] = []
    cur: list[str] = []
    closed_at: int | None = None
    i = 0
    n = len(s)

    while i < n:
        ch = s[i]
        if quote == "'":
            cur.append(ch)
            if ch == "'":
                if i + 1 < n and s[i + 1] == "'":
                    cur.append("'")
                    i += 2
                    continue
                quote = None
            i += 1
            continue
        if quote == '"':
            cur.append(ch)
            if ch == "\\" and i + 1 < n:
                cur.append(s[i + 1])
                i += 2
                continue
            if ch == '"':
                quote = None
            i += 1
            continue

        if ch in ("'", '"'):
            quote = ch
            cur.append(ch)
        elif ch == "[":
            bracket_depth += 1
            if bracket_depth > 1:
                cur.append(ch)
        elif ch == "]":
            bracket_depth -= 1
            if bracket_depth == 0:
                closed_at = i
                break
            cur.append(ch)
        elif ch == "{":
            brace_depth += 1
            cur.append(ch)
        elif ch == "}":
            if brace_depth > 0:
                brace_depth -= 1
            cur.append(ch)
        elif ch == "," and bracket_depth == 1 and brace_depth == 0:
            tokens.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
        i += 1

    if closed_at is None or quote is not None:
        return False, []
    if s[closed_at + 1 :].strip(" \t") != "":
        return False, []

    inner = s[1:closed_at].strip(" \t")
    if inner == "":
        return True, []

    tokens.append("".join(cur))
    cleaned = [tok.strip(" \t") for tok in tokens]
    # Allow a single trailing comma (e.g., ["a/**",]) without adding a phantom empty item.
    if len(cleaned) > 1 and cleaned[-1] == "":
        cleaned.pop()

    return True, [unquote_yaml_scalar(tok) for tok in cleaned]


def parse_frontmatter(lines: list[str]) -> tuple[bool, list[FrontmatterEntry]]:
    """Parse top-level YAML frontmatter entries. Returns (is_unclosed, entries)."""
    if not lines or not OPEN_FENCE_RE.match(lines[0]):
        return False, []

    close_idx: int | None = None
    for idx in range(1, len(lines)):
        if CLOSE_FENCE_RE.match(lines[idx]):
            close_idx = idx
            break

    if close_idx is None:
        return True, []

    fm_lines = lines[1:close_idx]
    entries: list[FrontmatterEntry] = []
    i = 0
    n = len(fm_lines)

    while i < n:
        raw_line = fm_lines[i]
        stripped = raw_line.strip(" \t")
        if not stripped or stripped.startswith("#"):
            i += 1
            continue

        m = TOP_KEY_RE.match(raw_line)
        if m is None:
            i += 1
            continue

        key = m.group(1)
        canonical = DELIVERY_KEYS.get(key.lower(), key.lower())
        key_line = i + 2
        rest = strip_yaml_comment(m.group(2) or "")

        if rest.startswith("["):
            buf = rest
            j = i + 1
            while not _flow_list_closed(buf) and j < n:
                if TOP_KEY_RE.match(fm_lines[j]):
                    break
                chunk = strip_yaml_comment(fm_lines[j])
                if chunk:
                    buf = f"{buf} {chunk}"
                j += 1
            ok, items = parse_flow_list(buf)
            entries.append(
                FrontmatterEntry(
                    key=key,
                    canonical_key=canonical,
                    line=key_line,
                    kind="inline_list" if ok else "malformed_list",
                    items=tuple(items),
                )
            )
            i = j
            continue

        if rest in BLOCK_SCALAR_MARKERS:
            j = i + 1
            chunks: list[str] = []
            while j < n:
                nxt = fm_lines[j]
                if nxt.strip(" \t") == "":
                    j += 1
                    continue
                if nxt[0] not in (" ", "\t"):
                    break
                chunks.append(nxt.strip())
                j += 1
            entries.append(
                FrontmatterEntry(
                    key=key,
                    canonical_key=canonical,
                    line=key_line,
                    kind="multiline_scalar",
                    scalar="\n".join(chunks).strip(),
                )
            )
            i = j
            continue

        if rest == "":
            j = i + 1
            while j < n:
                nxt_stripped = fm_lines[j].strip(" \t")
                if not nxt_stripped or nxt_stripped.startswith("#"):
                    j += 1
                    continue
                break

            if j < n and BLOCK_ITEM_RE.match(fm_lines[j]) is not None:
                block_items: list[tuple[str, bool]] = []
                while j < n:
                    nxt = fm_lines[j]
                    nxt_stripped = nxt.strip(" \t")
                    if not nxt_stripped or nxt_stripped.startswith("#"):
                        j += 1
                        continue
                    item_m = BLOCK_ITEM_RE.match(nxt)
                    if item_m is not None:
                        item_raw = strip_yaml_comment(item_m.group(1) or "")
                        block_items.append(unquote_yaml_scalar(item_raw))
                        j += 1
                        continue
                    if nxt[0] in (" ", "\t"):
                        j += 1
                        continue
                    break
                entries.append(
                    FrontmatterEntry(
                        key=key,
                        canonical_key=canonical,
                        line=key_line,
                        kind="block_list",
                        items=tuple(block_items),
                    )
                )
                i = j
                continue

            if j < n and fm_lines[j][0] in (" ", "\t"):
                first_val = strip_yaml_comment(fm_lines[j])
                if first_val.startswith("["):
                    buf = first_val
                    j += 1
                    while not _flow_list_closed(buf) and j < n:
                        if TOP_KEY_RE.match(fm_lines[j]):
                            break
                        chunk = strip_yaml_comment(fm_lines[j])
                        if chunk:
                            buf = f"{buf} {chunk}"
                        j += 1
                    ok, items = parse_flow_list(buf)
                    entries.append(
                        FrontmatterEntry(
                            key=key,
                            canonical_key=canonical,
                            line=key_line,
                            kind="inline_list" if ok else "malformed_list",
                            items=tuple(items),
                        )
                    )
                    i = j
                    continue

                indented_vals: list[str] = []
                while j < n:
                    nxt = fm_lines[j]
                    nxt_stripped = nxt.strip(" \t")
                    if not nxt_stripped or nxt_stripped.startswith("#"):
                        j += 1
                        continue
                    if nxt[0] not in (" ", "\t"):
                        break
                    cleaned_val = strip_yaml_comment(nxt)
                    if cleaned_val:
                        indented_vals.append(cleaned_val)
                    j += 1

                if indented_vals and not any(TOP_KEY_RE.match(v) for v in indented_vals):
                    if len(indented_vals) == 1:
                        val, was_quoted = unquote_yaml_scalar(indented_vals[0])
                        entries.append(
                            FrontmatterEntry(
                                key=key,
                                canonical_key=canonical,
                                line=key_line,
                                kind="scalar",
                                scalar=val,
                                scalar_quoted=was_quoted,
                            )
                        )
                    else:
                        val, was_quoted = unquote_yaml_scalar(" ".join(indented_vals))
                        entries.append(
                            FrontmatterEntry(
                                key=key,
                                canonical_key=canonical,
                                line=key_line,
                                kind="multiline_scalar",
                                scalar=val,
                                scalar_quoted=was_quoted,
                            )
                        )
                    i = j
                    continue

            entries.append(
                FrontmatterEntry(
                    key=key,
                    canonical_key=canonical,
                    line=key_line,
                    kind="empty",
                )
            )
            i = j
            continue

        val, was_quoted = unquote_yaml_scalar(rest)
        entries.append(
            FrontmatterEntry(
                key=key,
                canonical_key=canonical,
                line=key_line,
                kind="scalar",
                scalar=val,
                scalar_quoted=was_quoted,
            )
        )
        i += 1

    return False, entries


def _empty_conditional_reason(entry: FrontmatterEntry) -> str | None:
    """Return an error reason if a paths:/globs: entry is empty or malformed, else None."""
    if entry.kind == "empty":
        return f"'{entry.key}:' has no patterns"
    if entry.kind == "malformed_list":
        return f"'{entry.key}:' has a malformed or unclosed inline list"
    if entry.kind in ("inline_list", "block_list"):
        if not entry.items:
            return f"'{entry.key}:' list is empty"
        for val, quoted in entry.items:
            s = val.strip()
            if not s or (not quoted and s.lower() in YAML_NULL_LITERALS):
                return f"'{entry.key}:' contains an empty pattern entry"
        return None
    s = entry.scalar.strip()
    if not s or (not entry.scalar_quoted and s.lower() in YAML_NULL_LITERALS):
        return f"'{entry.key}:' is empty"
    if entry.canonical_key == "globs" and all(not part.strip() for part in s.split(",")):
        return f"'{entry.key}:' contains no non-empty glob patterns"
    return None


def check_text(rel_path: str, raw_bytes: bytes, *, is_shared_rules: bool) -> list[Finding]:
    """Validate rule delivery metadata for raw UTF-8 file bytes."""
    body_bytes = raw_bytes[3:] if raw_bytes.startswith(b"\xef\xbb\xbf") else raw_bytes
    text = body_bytes.decode("utf-8")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    lines = text.split("\n") if text else []

    is_unclosed, entries = parse_frontmatter(lines)
    if is_unclosed:
        return [
            Finding(
                rel_path,
                1,
                "unclosed-frontmatter",
                "YAML frontmatter opened with '---' on line 1 is never closed",
            )
        ]

    findings: list[Finding] = []
    seen_delivery: dict[str, int] = {}
    always_on: list[tuple[int, str]] = []
    conditional: list[tuple[int, str]] = []

    for entry in entries:
        ck = entry.canonical_key

        # Invariant 2: duplicate delivery keys.
        if ck in DELIVERY_CANONICAL_SET:
            if ck in seen_delivery:
                findings.append(
                    Finding(
                        rel_path,
                        entry.line,
                        "duplicate-delivery-key",
                        f"duplicate delivery key '{ck}' (first declared on line {seen_delivery[ck]})",
                    )
                )
            else:
                seen_delivery[ck] = entry.line

        # Invariant 2: empty or malformed paths:/globs:.
        if ck in ("paths", "globs"):
            reason = _empty_conditional_reason(entry)
            if reason is not None:
                findings.append(Finding(rel_path, entry.line, "empty-conditional-metadata", reason))

        # Invariant 3: Cursor-only / Antigravity-only key leakage in shared/rules.
        if is_shared_rules and ck in SHARED_RULES_FORBIDDEN_KEYS:
            platform = SHARED_RULES_FORBIDDEN_KEYS[ck]
            findings.append(
                Finding(
                    rel_path,
                    entry.line,
                    "platform-key-leakage",
                    (
                        f"shared/rules must not declare {platform} key '{ck}:' "
                        "(use no frontmatter for Always-On or 'paths:' only for Conditional)"
                    ),
                )
            )

        # Invariant 1 classification: Always-On vs Conditional.
        val_norm = entry.scalar.strip().lower() if entry.kind in ("scalar", "multiline_scalar") else ""
        if ck == "alwaysApply":
            if val_norm == "true":
                always_on.append((entry.line, "alwaysApply: true"))
        elif ck == "trigger":
            if val_norm in ALWAYS_ON_TRIGGERS:
                always_on.append((entry.line, f"trigger: {entry.scalar.strip()}"))
            elif val_norm in CONDITIONAL_TRIGGERS:
                conditional.append((entry.line, f"trigger: {entry.scalar.strip()}"))
        elif ck == "delivery":
            if val_norm in ALWAYS_ON_DELIVERIES:
                always_on.append((entry.line, f"delivery: {entry.scalar.strip()}"))
            elif val_norm in CONDITIONAL_DELIVERIES:
                conditional.append((entry.line, f"delivery: {entry.scalar.strip()}"))
        elif ck in ("paths", "globs"):
            conditional.append((entry.line, f"{ck}:"))

    if always_on and conditional:
        conflict_line = max(always_on[0][0], conditional[0][0])
        ao_desc = ", ".join(dict.fromkeys(label for _, label in always_on))
        cond_desc = ", ".join(dict.fromkeys(label for _, label in conditional))
        findings.append(
            Finding(
                rel_path,
                conflict_line,
                "conflicting-delivery-metadata",
                f"combines Always-On ({ao_desc}) with Conditional ({cond_desc})",
            )
        )

    findings.sort(key=lambda f: (f.file, f.line, f.code, f.message))
    return findings


def _is_ignored_filename(name: str) -> bool:
    """Return True for macOS metadata or backup filenames that must be skipped."""
    if name == ".DS_Store" or name.startswith("._"):
        return True
    if ".bak." in name or name.endswith(".bak"):
        return True
    return False


def _is_ignored_subdir(name: str) -> bool:
    """Return True for ignored subdirectories relative to a scan target dir."""
    return name in IGNORED_SUBDIR_NAMES or name.startswith("._") or ".bak." in name


def _display_rel(path: Path, root: Path) -> str:
    """Return POSIX path relative to root when under root, else resolved POSIX path."""
    resolved = path.resolve()
    root_resolved = root.resolve()
    try:
        return resolved.relative_to(root_resolved).as_posix()
    except ValueError:
        return resolved.as_posix()


def _is_shared_rules_file(path: Path, root: Path) -> bool:
    """Return True when path is inside <root>/shared/rules/."""
    try:
        rel = path.resolve().relative_to(root.resolve()).as_posix().strip("/")
    except ValueError:
        return False
    return rel.startswith("shared/rules/")


def discover_rule_files(root: Path, dirs: list[str]) -> list[tuple[Path, str, bool]]:
    """Collect sorted, deduplicated (path, rel_posix_path, is_shared_rules) tuples."""
    by_resolved: dict[Path, tuple[Path, str, bool]] = {}

    for raw_dir in dirs:
        if not raw_dir.strip():
            raise ValueError("empty directory argument passed to --dirs")
        norm_dir = raw_dir.replace("\\", "/")
        target_dir = root / norm_dir
        if not target_dir.is_dir():
            raise FileNotFoundError(f"target directory not found: {target_dir}")

        for p in target_dir.rglob("*"):
            rel_to_target = p.relative_to(target_dir)
            if any(_is_ignored_subdir(part) for part in rel_to_target.parts[:-1]):
                continue
            if not p.is_file():
                continue
            if _is_ignored_filename(p.name):
                continue
            if p.suffix.lower() not in RULE_SUFFIXES:
                continue

            resolved = p.resolve()
            rel_posix = _display_rel(p, root)
            is_shared = _is_shared_rules_file(p, root)
            if resolved not in by_resolved:
                by_resolved[resolved] = (p, rel_posix, is_shared)

    return sorted(by_resolved.values(), key=lambda item: item[1])


def build_parser() -> argparse.ArgumentParser:
    """Build the CLI argument parser with bash and PowerShell usage examples."""
    epilog = (
        "Examples:\n"
        "  macOS / Linux (bash):\n"
        "    python3 scripts/check-rule-metadata.py --root .\n"
        "    python3 scripts/check-rule-metadata.py --root . --dirs shared/rules .claude/rules\n"
        "    python3 scripts/check-rule-metadata.py --root . --quiet\n"
        "\n"
        "  Windows (PowerShell):\n"
        "    python scripts/check-rule-metadata.py --root .\n"
        "    python scripts/check-rule-metadata.py --root . --dirs shared/rules .claude/rules\n"
        "    python scripts/check-rule-metadata.py --root . --quiet\n"
    )
    ap = argparse.ArgumentParser(
        prog="check-rule-metadata.py",
        description=(
            "Verify rule files do not declare conflicting Always-On and Conditional "
            "delivery metadata, malformed/empty conditional keys, duplicate delivery "
            "keys, or platform-specific key leakage in shared/rules."
        ),
        epilog=epilog,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument(
        "--root",
        metavar="DIR",
        default=None,
        help="Repository root directory (default: parent of this script's directory).",
    )
    ap.add_argument(
        "--dirs",
        metavar="DIR",
        nargs="+",
        action="extend",
        default=None,
        help="Rule directories relative to --root to scan (default: shared/rules).",
    )
    ap.add_argument(
        "--quiet",
        action="store_true",
        help="Suppress individual findings and print only the summary line.",
    )
    return ap


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    root = Path(args.root) if args.root else Path(__file__).resolve().parent.parent
    if not root.is_dir():
        print(f"check-rule-metadata: root directory not found: {root}", file=sys.stderr)
        return 2

    target_dirs = args.dirs if args.dirs is not None else ["shared/rules"]
    try:
        files = discover_rule_files(root, target_dirs)
    except (FileNotFoundError, ValueError, OSError) as exc:
        print(f"check-rule-metadata: {exc}", file=sys.stderr)
        return 2

    all_findings: list[Finding] = []
    for path, rel_posix, is_shared in files:
        try:
            raw_bytes = path.read_bytes()
            all_findings.extend(check_text(rel_posix, raw_bytes, is_shared_rules=is_shared))
        except (OSError, UnicodeDecodeError) as exc:
            print(f"check-rule-metadata: cannot read {rel_posix}: {exc}", file=sys.stderr)
            return 2

    all_findings.sort(key=lambda f: (f.file, f.line, f.code, f.message))
    if not args.quiet:
        for finding in all_findings:
            print(finding.format())

    print(f"check-rule-metadata: {len(files)} file(s) checked, {len(all_findings)} error(s)")
    return 1 if all_findings else 0


if __name__ == "__main__":
    sys.exit(main())
