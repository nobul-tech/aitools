#!/usr/bin/env python3
"""test-check-markdown.py -- unit and integration tests for scripts/check-markdown.py.

Intent:
    Purpose: Verify all behavior of scripts/check-markdown.py via strict RED->GREEN
    TDD across core MD* rules, relative links and GitHub-slug anchors, intent block
    validation (--check-intent / --strict-intent), ASCII diagram hygiene, cross-file
    prose deduplication (--dupes), advisory plain-positive instructions
    (--instructions), macOS metadata checks (--check-macos-meta), git target
    selection (--staged, --base, --all), and engine routing (--engine
    auto|python|cli2).
    Scope: End-to-end CLI tests of scripts/check-markdown.py using isolated temp
    directories and temp git repos on macOS, Linux, and Windows.
    Audience: Maintainers, CI workflows across macOS/Linux/Windows, and reviewers.

Usage:
    macOS / Linux (bash):
        python3 tests/markdown/test-check-markdown.py -v
    Windows (PowerShell):
        python tests/markdown/test-check-markdown.py -v

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = REPO_ROOT / "scripts" / "check-markdown.py"


def _write_lf(path: Path, text: str) -> Path:
    """Write UTF-8 LF text without platform newline translation."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.encode("utf-8"))
    return path


def _run_checker(
    args: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run scripts/check-markdown.py as a subprocess with UTF-8 decoding."""
    if not SCRIPT_PATH.is_file():
        raise FileNotFoundError(f"Missing target script: {SCRIPT_PATH}")
    cmd = [sys.executable, str(SCRIPT_PATH), *args]
    proc = subprocess.run(
        cmd,
        cwd=str(cwd) if cwd is not None else None,
        env=env,
        capture_output=True,
        timeout=30,
        check=False,
    )
    return subprocess.CompletedProcess(
        args=proc.args,
        returncode=proc.returncode,
        stdout=proc.stdout.decode("utf-8", errors="replace"),
        stderr=proc.stderr.decode("utf-8", errors="replace"),
    )


def _combined(proc: subprocess.CompletedProcess[str]) -> str:
    return f"{proc.stdout}\n{proc.stderr}"


def _git(repo: Path, *args: str) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        ["git", "-C", str(repo), *args],
        capture_output=True,
        timeout=30,
        check=False,
    )
    res = subprocess.CompletedProcess(
        args=proc.args,
        returncode=proc.returncode,
        stdout=proc.stdout.decode("utf-8", errors="replace"),
        stderr=proc.stderr.decode("utf-8", errors="replace"),
    )
    if res.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed ({res.returncode}): {res.stderr}")
    return res


def _init_git_repo(repo: Path) -> None:
    _git(repo, "init", "-b", "main")
    _git(repo, "config", "user.name", "Test User")
    _git(repo, "config", "user.email", "test@example.com")
    _git(repo, "config", "core.autocrlf", "false")


def _strip_jsonc_comments(text: str) -> str:
    """Strip // and /* */ comments outside double-quoted JSON strings."""
    out: list[str] = []
    i = 0
    n = len(text)
    in_string = False
    while i < n:
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            if i + 1 >= n:
                raise ValueError("Unterminated /* block comment in JSONC")
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _parse_jsonc(text: str) -> object:
    """Parse JSONC text by stripping comments outside string literals."""
    return json.loads(_strip_jsonc_comments(text))


def _create_fake_cli2(
    bin_dir: Path,
    exit_code: int,
    stdout_msg: str,
    *,
    stderr_msg: str = "",
    capture_file: Path | None = None,
) -> Path:
    """Create a cross-platform fake markdownlint-cli2 executable on PATH."""
    bin_dir.mkdir(parents=True, exist_ok=True)
    helper_py = bin_dir / "_fake_cli2.py"
    cap_str = str(capture_file) if capture_file is not None else ""
    _write_lf(
        helper_py,
        (
            "import json, pathlib, sys\n"
            "def _strip_jsonc(text):\n"
            "    out, i, n, in_str = [], 0, len(text), False\n"
            "    while i < n:\n"
            "        ch = text[i]\n"
            "        if in_str:\n"
            "            out.append(ch)\n"
            "            if ch == '\\\\' and i + 1 < n:\n"
            "                out.append(text[i + 1])\n"
            "                i += 2\n"
            "                continue\n"
            "            if ch == '\"':\n"
            "                in_str = False\n"
            "            i += 1\n"
            "            continue\n"
            "        if ch == '\"':\n"
            "            in_str = True\n"
            "            out.append(ch)\n"
            "            i += 1\n"
            "            continue\n"
            "        if ch == '/' and i + 1 < n and text[i + 1] == '/':\n"
            "            i += 2\n"
            "            while i < n and text[i] != '\\n':\n"
            "                i += 1\n"
            "            continue\n"
            "        if ch == '/' and i + 1 < n and text[i + 1] == '*':\n"
            "            i += 2\n"
            "            while i + 1 < n and not (text[i] == '*' and text[i + 1] == '/'):\n"
            "                if text[i] == '\\n':\n"
            "                    out.append('\\n')\n"
            "                i += 1\n"
            "            if i + 1 >= n:\n"
            "                raise ValueError('Unterminated block comment in JSONC')\n"
            "            i += 2\n"
            "            continue\n"
            "        out.append(ch)\n"
            "        i += 1\n"
            "    return ''.join(out)\n"
            "marker = sys.argv[1:]\n"
            f"cap_path = {cap_str!r}\n"
            "if cap_path:\n"
            "    cfg_data = None\n"
            "    for idx, arg in enumerate(marker):\n"
            "        if arg == '--config' and idx + 1 < len(marker):\n"
            "            p = pathlib.Path(marker[idx + 1])\n"
            "            if p.is_file():\n"
            "                cfg_data = json.loads(_strip_jsonc(p.read_text(encoding='utf-8')))\n"
            "    pathlib.Path(cap_path).write_text(\n"
            "        json.dumps({'argv': marker, 'config': cfg_data}), encoding='utf-8'\n"
            "    )\n"
            f"out_msg = {stdout_msg!r}\n"
            f"err_msg = {stderr_msg!r}\n"
            "if out_msg:\n"
            "    print(out_msg)\n"
            "if err_msg:\n"
            "    print(err_msg, file=sys.stderr)\n"
            "if not cap_path:\n"
            "    print('CLI2_ARGV=' + json.dumps(marker))\n"
            f"sys.exit({exit_code})\n"
        ),
    )
    if os.name == "nt":
        wrapper = bin_dir / "markdownlint-cli2.cmd"
        wrapper.write_bytes(
            f'@echo off\r\n"{sys.executable}" "{helper_py}" %*\r\n'.encode("utf-8")
        )
        return wrapper
    wrapper = bin_dir / "markdownlint-cli2"
    _write_lf(
        wrapper,
        f'#!/bin/sh\nexec "{sys.executable}" "{helper_py}" "$@"\n',
    )
    wrapper.chmod(wrapper.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return wrapper


def _clean_doc(title: str = "Sample Doc", body: str = "Short valid line.") -> str:
    return (
        f"# {title}\n"
        "\n"
        "## Intent\n"
        "\n"
        "### Purpose\n"
        "\n"
        "Deliver a clean sample fixture.\n"
        "\n"
        "### Scope\n"
        "\n"
        "Single test document only.\n"
        "\n"
        "### Audience\n"
        "\n"
        "Automated unit tests.\n"
        "\n"
        "## Details\n"
        "\n"
        f"{body}\n"
    )


class TestCliAndExitCodes(unittest.TestCase):
    """Verify CLI usage, --help, argument validation, and exit codes 0/1/2."""

    def test_help_exits_zero_and_shows_flags(self) -> None:
        proc = _run_checker(["--help"])
        self.assertEqual(proc.returncode, 0, _combined(proc))
        out = proc.stdout
        for flag in (
            "--staged",
            "--base",
            "--all",
            "--root",
            "--dupes",
            "--check-intent",
            "--strict-intent",
            "--instructions",
            "--check-macos-meta",
            "--engine",
        ):
            self.assertIn(flag, out)

    def test_no_targets_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = _run_checker(["--root", tmp])
            self.assertEqual(proc.returncode, 2, _combined(proc))

    def test_missing_explicit_file_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = _run_checker(["--root", tmp, str(Path(tmp) / "nope.md")])
            self.assertEqual(proc.returncode, 2, _combined(proc))

    def test_missing_root_dir_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = _run_checker(["--root", str(Path(tmp) / "missing"), "--all"])
            self.assertEqual(proc.returncode, 2, _combined(proc))

    def test_clean_document_exits_zero(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _write_lf(root / "doc.md", _clean_doc())
            proc = _run_checker(["--root", tmp, "--engine", "python", "--check-intent", str(doc)])
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertIn("1 file(s) checked", proc.stdout)
            self.assertIn("0 error(s)", proc.stdout)


class TestCoreMarkdownRules(unittest.TestCase):
    """Verify every built-in MD* rule in --engine python."""

    def _check_text(
        self,
        rel_path: str,
        content: str | bytes,
        extra_args: list[str] | None = None,
    ) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target = root / rel_path
            target.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(content, bytes):
                target.write_bytes(content)
            else:
                target.write_bytes(content.encode("utf-8"))
            args = ["--root", tmp, "--engine", "python", *(extra_args or []), str(target)]
            return _run_checker(args)

    def test_md001_heading_increment(self) -> None:
        bad = "# Title\n\n### Skipped H2\n\nBody.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD001", _combined(proc))

        good = "# Title\n\n## Section\n\n### Sub\n\n## Back to Two\n\nBody.\n"
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md004_unordered_list_dash_only(self) -> None:
        bad_star = "# Title\n\n* star item\n"
        proc1 = self._check_text("a.md", bad_star)
        self.assertEqual(proc1.returncode, 1, _combined(proc1))
        self.assertIn("MD004", _combined(proc1))

        bad_plus = "# Title\n\n+ plus item\n"
        proc2 = self._check_text("a.md", bad_plus)
        self.assertEqual(proc2.returncode, 1, _combined(proc2))
        self.assertIn("MD004", _combined(proc2))

        good = "# Title\n\n- dash item\n\n***\n\n*italic* and **bold** text.\n"
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md009_trailing_spaces(self) -> None:
        bad = "# Title\n\nLine with trailing space. \n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD009", _combined(proc))

    def test_md010_hard_tabs(self) -> None:
        bad = "# Title\n\nText\twith tab.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD010", _combined(proc))

    def test_md012_multiple_consecutive_blank_lines(self) -> None:
        bad = "# Title\n\n\nBody.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD012", _combined(proc))

        # Blank lines inside a fenced code block are permitted.
        good = "# Title\n\n```text\nline1\n\n\nline2\n```\n"
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md013_line_length_strict_false_exemptions(self) -> None:
        # Prose line >80 cols WITH whitespace past col 80 MUST fail.
        bad = (
            "# Title\n\n"
            "This is a deliberately long line of prose that easily exceeds eighty characters and has spaces past column eighty.\n"
        )
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD013", _combined(proc))

        # Exemptions: YAML frontmatter, tables, fenced code blocks, and lines with NO whitespace past col 80.
        good = (
            "---\n"
            "name: sample\n"
            "description: this yaml frontmatter value is intentionally longer than eighty characters to verify exemption\n"
            "---\n"
            "\n"
            "# Title\n"
            "\n"
            "See https://example.com/very/long/path/without/any/spaces/past/column/eighty/at/all/for/testing\n"
            "\n"
            "| Column A | Column B |\n"
            "| --- | --- |\n"
            "| This table cell line is intentionally much longer than eighty characters with many spaces inside | OK |\n"
            "\n"
            "```bash\n"
            "echo this fenced code line is intentionally longer than eighty characters with lots of spaces\n"
            "```\n"
        )
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md022_blanks_around_headings(self) -> None:
        bad_below = "# Title\nBody right after heading.\n"
        proc1 = self._check_text("a.md", bad_below)
        self.assertEqual(proc1.returncode, 1, _combined(proc1))
        self.assertIn("MD022", _combined(proc1))

        bad_above = "# Title\n\nParagraph.\n## Heading Without Blank Above\n\nMore.\n"
        proc2 = self._check_text("a.md", bad_above)
        self.assertEqual(proc2.returncode, 1, _combined(proc2))
        self.assertIn("MD022", _combined(proc2))

    def test_md024_duplicate_sibling_headings_only(self) -> None:
        bad = "# Title\n\n## Alpha\n\nText.\n\n## Alpha\n\nMore.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD024", _combined(proc))

        # Same subheading under different parents is allowed (siblings_only: true).
        good = (
            "# Title\n\n"
            "## Alpha\n\n### Details\n\nOne.\n\n"
            "## Beta\n\n### Details\n\nTwo.\n"
        )
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md025_single_h1_and_nested_4backtick_fence(self) -> None:
        bad = "# First\n\nBody.\n\n# Second\n\nMore.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD025", _combined(proc))

        # 4-backtick fence enclosing a 3-backtick block AND a nested `# H1` must pass!
        nested = (
            "# Real Title\n"
            "\n"
            "````markdown\n"
            "# Example Nested H1\n"
            "\n"
            "```text\n"
            "inner block\n"
            "```\n"
            "\n"
            "# Another Nested H1\n"
            "````\n"
        )
        proc_ok = self._check_text("a.md", nested)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md031_blanks_around_fences(self) -> None:
        bad = "# Title\n\nIntro:\n```text\nhello\n```\nAfter.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD031", _combined(proc))

        unclosed = "# Title\n\n```text\nnever closed\n"
        proc_unclosed = self._check_text("a.md", unclosed)
        self.assertEqual(proc_unclosed.returncode, 1, _combined(proc_unclosed))
        self.assertIn("MD031", _combined(proc_unclosed))

    def test_md032_blanks_around_lists(self) -> None:
        bad_before = "# Title\n\nIntro:\n- item one\n- item two\n"
        proc1 = self._check_text("a.md", bad_before)
        self.assertEqual(proc1.returncode, 1, _combined(proc1))
        self.assertIn("MD032", _combined(proc1))

        bad_after = "# Title\n\n- item one\n- item two\nTrailing line.\n"
        proc2 = self._check_text("a.md", bad_after)
        self.assertEqual(proc2.returncode, 1, _combined(proc2))
        self.assertIn("MD032", _combined(proc2))

        good = "# Title\n\nIntro:\n\n- item one that wraps\n  onto the next line\n- item two\n\nTrailing line.\n"
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md036_emphasis_as_heading(self) -> None:
        bad = "# Title\n\n**Fake Heading**\n\nBody.\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD036", _combined(proc))

        # Trailing punctuation or mixed prose is NOT a fake heading.
        good = "# Title\n\n**Note:**\n\n**Bold** followed by prose.\n"
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md040_fenced_code_language(self) -> None:
        bad = "# Title\n\n```\nhello\n```\n"
        proc = self._check_text("a.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD040", _combined(proc))

        # Inline triple-backtick code span on a line must NOT open a fence.
        good = "# Title\n\n```inline code```\n"
        proc_ok = self._check_text("a.md", good)
        self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_md041_first_line_h1_and_exemptions(self) -> None:
        bad = "## Not H1\n\nBody.\n"
        proc = self._check_text("docs/normal.md", bad)
        self.assertEqual(proc.returncode, 1, _combined(proc))
        self.assertIn("MD041", _combined(proc))

        # Exempt: **/CLAUDE.md and ##-titled rules.
        for rel in (
            "CLAUDE.md",
            "sub/CLAUDE.md",
            "shared/rules/my-rule.md",
            ".claude/rules/my-rule.md",
            ".cursor/rules/my-rule.mdc",
        ):
            proc_ok = self._check_text(rel, "## Rule Title\n\nBody.\n")
            self.assertEqual(proc_ok.returncode, 0, f"{rel}: {_combined(proc_ok)}")

    def test_md047_newline_crlf_and_bom(self) -> None:
        no_nl = self._check_text("a.md", b"# Title\n\nBody.")
        self.assertEqual(no_nl.returncode, 1, _combined(no_nl))
        self.assertIn("MD047", _combined(no_nl))

        extra_nl = self._check_text("a.md", b"# Title\n\nBody.\n\n")
        self.assertEqual(extra_nl.returncode, 1, _combined(extra_nl))
        self.assertIn("MD047", _combined(extra_nl))

        crlf = self._check_text("a.md", b"# Title\r\n\r\nBody.\r\n")
        self.assertEqual(crlf.returncode, 1, _combined(crlf))
        self.assertIn("MD047", _combined(crlf))

        bom = self._check_text("a.md", b"\xef\xbb\xbf# Title\n\nBody.\n")
        self.assertEqual(bom.returncode, 1, _combined(bom))
        self.assertIn("MD047", _combined(bom))


def _md013_line(total: int, last_space_col: int, prefix: str = "") -> str:
    """Return a line `total` columns long whose last space is at 1-based column `last_space_col`."""
    head = prefix + "x" * (last_space_col - 1 - len(prefix))
    return head + " " + "w" * (total - last_space_col)


# (label, block lines, index of the probed line in the block, expected MD013 failure).
# Expected verdicts follow the repo .markdownlint-cli2.jsonc MD013 settings
# (line_length 80, tables false, code_blocks false, strict false, stern false,
# headings default true) as markdownlint v0.42 applies them: a line fails when
# it is still longer than 80 after its last run of non-whitespace is cut to
# one character, i.e. when that last run starts past column 80. Lengths count
# UTF-16 code units, and only ASCII space, tab, CR, LF and FF are whitespace.
MD013_PARITY_CASES: list[tuple[str, list[str], int, bool]] = [
    ("80 columns", [_md013_line(80, 75)], 0, False),
    ("81 columns, last word starts at column 81", [_md013_line(81, 80)], 0, True),
    ("84 columns, last word starts at column 81", [_md013_line(84, 80)], 0, True),
    ("84 columns, space at column 82", [_md013_line(84, 82)], 0, True),
    ("84 columns, last word starts at column 80", [_md013_line(84, 79)], 0, False),
    ("90 columns, no whitespace", ["x" * 90], 0, False),
    ("heading, last word starts at column 81", [_md013_line(84, 80, "## ")], 0, True),
    ("list item, last word starts at column 81", [_md013_line(84, 80, "- ")], 0, True),
    (
        "table row, 100 columns with spaces",
        ["| A | B |", "| --- | --- |", "| " + _md013_line(90, 85) + " | b |"],
        2,
        False,
    ),
    (
        "table row without outer pipes, 96 columns with spaces",
        ["A | B", "--- | ---", _md013_line(90, 85) + " | b"],
        2,
        False,
    ),
    (
        "table row inside a blockquote, 102 columns with spaces",
        ["> | A | B |", "> | --- | --- |", "> | " + _md013_line(90, 85) + " | b |"],
        2,
        False,
    ),
    (
        "table row indented 4 columns inside a list item, 104 columns with spaces",
        ["- item:", "", "    | A | B |", "    | --- | --- |", "    | " + _md013_line(90, 85) + " | b |"],
        4,
        False,
    ),
    (
        "line after a thematic break *** that ends a table",
        ["| A | B |", "| --- | --- |", "| a | b |", "***", _md013_line(84, 80)],
        4,
        True,
    ),
    (
        "line after a thematic break - - - that ends a table",
        ["| A | B |", "| --- | --- |", "| a | b |", "- - -", _md013_line(84, 80)],
        4,
        True,
    ),
    (
        "line in an HTML block that ends a table",
        ["| A | B |", "| --- | --- |", "| a | b |", "<div>", _md013_line(84, 80), "</div>"],
        4,
        True,
    ),
    (
        "list item directly after a table",
        ["| A | B |", "| --- | --- |", "| a | b |", _md013_line(84, 80, "- ")],
        3,
        True,
    ),
    *[
        (
            f"line after an empty list item {marker} that ends a table",
            ["| A | B |", "| --- | --- |", "| a | b |", marker, _md013_line(84, 80)],
            4,
            True,
        )
        for marker in ("-", "*", "+", "1.", "1)")
    ],
    (
        "line after an indented code line that ends a table",
        ["| A | B |", "| --- | --- |", "| a | b |", "    code", _md013_line(84, 80)],
        4,
        True,
    ),
    (
        "line inside an HTML comment block after a table",
        ["| A | B |", "| --- | --- |", "| a | b |", "<!--", _md013_line(84, 80), "-->"],
        4,
        True,
    ),
    ("HTML comment on one line, 90 columns", ["<!-- " + _md013_line(86, 80) + " -->"], 0, True),
    ("pipe line that is not a table", ["| " + _md013_line(90, 85) + " | b |"], 0, True),
    (
        "header and delimiter cell counts differ, so not a table",
        ["| A | B |", "| --- |", "| " + _md013_line(90, 85) + " | b |"],
        2,
        True,
    ),
    ("fenced code, 100 columns with spaces", ["```text", _md013_line(100, 95), "```"], 1, False),
    ("emoji counts as two columns", ["x" * 77 + "\U0001F600" + " w"], 0, True),
    ("no-break space is not whitespace", ["x" * 70 + " " + "y" * 10 + "\u00a0zz"], 0, False),
    # A line with no pipe after table-like rows that markdownlint never reads
    # as a table (or whose table it has already ended) is checked.
    (
        "line dedented to column 0 after a table in a list item",
        ["- item", "", "  | A | B |", "  | --- | --- |", "  | a | b |", _md013_line(85, 81)],
        5,
        True,
    ),
    (
        "line dedented to column 1 after a table in a list item",
        ["- item", "", "  | A | B |", "  | --- | --- |", "  | a | b |", " " + _md013_line(84, 80)],
        5,
        True,
    ),
    (
        "line dedented to column 0 after a table in an ordered list item",
        ["1. item", "", "   | A | B |", "   | --- | --- |", "   | a | b |", _md013_line(85, 81)],
        5,
        True,
    ),
    (
        "line under a nested list after a table in the inner item",
        ["- a", "  - b", "", "    | A | B |", "    | --- | --- |", "  " + _md013_line(83, 79)],
        5,
        True,
    ),
    (
        "paragraph after an indented code block that looks like a table",
        ["    | A | B |", "    | --- | --- |", "    | a | b |", _md013_line(85, 81)],
        3,
        True,
    ),
    (
        "line after table rows inside a <div> HTML block",
        ["<div>", "| A | B |", "| --- | --- |", "| a | b |", _md013_line(85, 81), "</div>"],
        4,
        True,
    ),
    (
        "line after table rows inside a custom-tag HTML block",
        ["<x-foo>", "| A | B |", "| --- | --- |", "| a | b |", _md013_line(85, 81)],
        4,
        True,
    ),
    (
        "line after a lazy table header in a list item",
        ["- item", "| A | B |", "| --- | --- |", _md013_line(85, 81)],
        3,
        True,
    ),
    (
        "line after a delimiter row indented 4 columns",
        ["| A | B |", "    | --- | --- |", _md013_line(85, 81)],
        2,
        True,
    ),
]


def _md013_parity_doc() -> tuple[str, dict[int, str], set[int]]:
    """Build the MD013 parity fixture: (text, line number -> label, expected failing lines).

    Each case follows a short separator paragraph and a blank line, so a list,
    HTML block or table of one case cannot continue into the next case.
    """
    long_front = _md013_line(100, 95, "description: ")
    lines = ["---", "name: md013-parity", long_front, "---", "", "# MD013 parity", ""]
    labels: dict[int, str] = {3: "front matter, 100 columns with spaces"}
    expected: set[int] = set()
    for label, block, probe_idx, should_fail in MD013_PARITY_CASES:
        lines.extend(["Case.", ""])
        start = len(lines) + 1
        lines.extend(block)
        lines.append("")
        labels[start + probe_idx] = label
        if should_fail:
            expected.add(start + probe_idx)
    return "\n".join(lines).rstrip("\n") + "\n", labels, expected


class TestMd013EngineParity(unittest.TestCase):
    """Both MD013 engines give the same verdict at 80, 81 and 84 columns and on cli2's exemptions."""

    def _md013_lines(self, engine: str) -> tuple[set[int], dict[int, str], set[int]]:
        text, labels, expected = _md013_parity_doc()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shutil.copy(REPO_ROOT / ".markdownlint-cli2.jsonc", root / ".markdownlint-cli2.jsonc")
            doc = _write_lf(root / "md013-parity.md", text)
            proc = _run_checker(["--root", tmp, "--engine", engine, str(doc)])
        self.assertIn(proc.returncode, (0, 1), _combined(proc))
        hits = {int(m) for m in re.findall(r"md013-parity\.md:(\d+) MD013\b", _combined(proc))}
        return hits, labels, expected

    def _assert_verdicts(self, engine: str) -> None:
        hits, labels, expected = self._md013_lines(engine)
        wrong = [
            f"line {num} ({labels.get(num, 'unlabelled')}): "
            f"expected {'FAIL' if num in expected else 'pass'}, got {'FAIL' if num in hits else 'pass'}"
            for num in sorted(set(labels) | hits)
            if (num in hits) != (num in expected)
        ]
        self.assertEqual(wrong, [], f"--engine {engine} MD013 verdicts differ:\n" + "\n".join(wrong))

    def test_python_engine_md013_verdicts(self) -> None:
        self._assert_verdicts("python")

    @unittest.skipUnless(
        shutil.which("markdownlint-cli2"),
        "markdownlint-cli2 not on PATH: cli2 half of the MD013 parity test skipped",
    )
    def test_cli2_engine_md013_verdicts(self) -> None:
        self._assert_verdicts("cli2")


class TestLinksAndAnchors(unittest.TestCase):
    """Verify relative Markdown link existence and GitHub-slug #anchor checks."""

    def test_valid_relative_links_and_github_slugs_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "target.md",
                (
                    "# Target Guide\n\n"
                    "## Hook Engine (`1d6c-10`)\n\nText.\n\n"
                    "## Setup & Usage\n\nText.\n\n"
                    "### Notes\n\nOne.\n\n"
                    "## Second\n\n### Notes\n\nTwo.\n"
                ),
            )
            src = _write_lf(
                root / "index.md",
                (
                    "# Index\n\n"
                    "## Local Overview\n\n"
                    "See [local](#local-overview), [target](target.md),\n"
                    "[hook](target.md#hook-engine-1d6c-10),\n"
                    "[setup](target.md#setup--usage \"Optional title\"),\n"
                    "[dup](target.md#notes-1), and [web](https://example.com/x).\n\n"
                    "Inline code `[fake](does-not-exist.md#nope)` is ignored.\n"
                ),
            )
            proc = _run_checker(["--root", tmp, "--engine", "python", str(src)])
            self.assertEqual(proc.returncode, 0, _combined(proc))

    def test_broken_relative_file_link_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_lf(root / "index.md", "# Index\n\nSee [missing](no-such.md).\n")
            proc = _run_checker(["--root", tmp, "--engine", "python", str(src)])
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn("LINK001", _combined(proc))

    def test_broken_anchor_same_and_cross_file_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(root / "target.md", "# Target\n\n## Real Heading\n\nBody.\n")
            src_cross = _write_lf(
                root / "a.md",
                "# A\n\nSee [bad](target.md#wrong-heading).\n",
            )
            proc1 = _run_checker(["--root", tmp, "--engine", "python", str(src_cross)])
            self.assertEqual(proc1.returncode, 1, _combined(proc1))
            self.assertIn("LINK002", _combined(proc1))

            src_same = _write_lf(root / "b.md", "# B\n\nSee [bad](#missing-local).\n")
            proc2 = _run_checker(["--root", tmp, "--engine", "python", str(src_same)])
            self.assertEqual(proc2.returncode, 1, _combined(proc2))
            self.assertIn("LINK002", _combined(proc2))


class TestIntentChecks(unittest.TestCase):
    """Verify --check-intent and --strict-intent against shape.md."""

    def test_valid_h1_and_h2_rule_intent_pass_strict(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            h1_doc = _write_lf(root / "doc.md", _clean_doc())
            h2_rule = _write_lf(
                root / "shared" / "rules" / "demo.md",
                (
                    "## Demo Rule\n\n"
                    "### Intent\n\n"
                    "#### Purpose\n\nGovern demo behavior.\n\n"
                    "#### Scope\n\nOnly demo behavior.\n\n"
                    "#### Audience\n\nAll agents.\n"
                ),
            )
            proc = _run_checker(
                ["--root", tmp, "--engine", "python", "--strict-intent", str(h1_doc), str(h2_rule)]
            )
            self.assertEqual(proc.returncode, 0, _combined(proc))

    def test_missing_intent_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _write_lf(root / "doc.md", "# No Intent\n\nJust body.\n")
            proc = _run_checker(["--root", tmp, "--engine", "python", "--check-intent", str(doc)])
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn("INTENT001", _combined(proc))

    def test_legacy_intent_warns_by_default_and_errors_in_strict_mode(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            legacy_inline = _write_lf(
                root / "legacy1.md",
                (
                    "# Legacy One\n\n"
                    "**Intent**: **Purpose**: Demo. **Scope**: Demo. **Audience**: Devs.\n\n"
                    "## Later Section\n\n"
                    "### Intent\n\n"
                    "Section note.\n"
                ),
            )
            legacy_heading = _write_lf(
                root / "legacy2.md",
                (
                    "# Legacy Two\n\n"
                    "## Intent\n\n"
                    "**Purpose**: Demo. **Scope**: Demo. **Audience**: Devs.\n"
                ),
            )
            proc_warn = _run_checker(
                [
                    "--root",
                    tmp,
                    "--engine",
                    "python",
                    "--check-intent",
                    str(legacy_inline),
                    str(legacy_heading),
                ]
            )
            self.assertEqual(proc_warn.returncode, 0, _combined(proc_warn))
            self.assertIn("[WARN]", _combined(proc_warn))
            self.assertIn("INTENT002", _combined(proc_warn))

            proc_strict = _run_checker(
                [
                    "--root",
                    tmp,
                    "--engine",
                    "python",
                    "--strict-intent",
                    str(legacy_inline),
                    str(legacy_heading),
                ]
            )
            self.assertEqual(proc_strict.returncode, 1, _combined(proc_strict))
            self.assertIn("[ERROR]", _combined(proc_strict))
            self.assertIn("INTENT002", _combined(proc_strict))

    def test_malformed_intent_missing_subheading_or_wrong_level_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            missing_aud = _write_lf(
                root / "missing-aud.md",
                "# Doc\n\n## Intent\n\n### Purpose\n\nP.\n\n### Scope\n\nS.\n",
            )
            proc1 = _run_checker(
                ["--root", tmp, "--engine", "python", "--check-intent", str(missing_aud)]
            )
            self.assertEqual(proc1.returncode, 1, _combined(proc1))
            self.assertIn("INTENT003", _combined(proc1))

            wrong_level = _write_lf(
                root / "shared" / "rules" / "bad-rule.md",
                (
                    "## Rule Title\n\n"
                    "## Intent\n\n"
                    "### Purpose\n\nP.\n\n"
                    "### Scope\n\nS.\n\n"
                    "### Audience\n\nA.\n"
                ),
            )
            proc2 = _run_checker(
                ["--root", tmp, "--engine", "python", "--check-intent", str(wrong_level)]
            )
            self.assertEqual(proc2.returncode, 1, _combined(proc2))
            self.assertIn("INTENT004", _combined(proc2))

            empty_sub = _write_lf(
                root / "empty-sub.md",
                (
                    "# Doc\n\n"
                    "## Intent\n\n"
                    "### Purpose\n\nP.\n\n"
                    "### Scope\n\nS.\n\n"
                    "### Audience\n"
                ),
            )
            proc3 = _run_checker(
                ["--root", tmp, "--engine", "python", "--check-intent", str(empty_sub)]
            )
            self.assertEqual(proc3.returncode, 1, _combined(proc3))
            self.assertIn("INTENT005", _combined(proc3))

    def test_corrupt_vendored_skills_manifest_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(root / "scripts" / "vendored-skills.json", "{not valid json\n")
            doc = _write_lf(root / "doc.md", _clean_doc())
            proc = _run_checker(["--root", tmp, "--engine", "python", str(doc)])
            self.assertEqual(proc.returncode, 2, _combined(proc))

    def test_vendored_skills_and_scratch_excluded_from_intent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "scripts" / "vendored-skills.json",
                json.dumps({"sources": [{"id": "up", "skills": ["vendor-one"]}]}),
            )
            vendored = _write_lf(
                root / "shared" / "skills" / "vendor-one" / "SKILL.md",
                "# Upstream Skill\n\nNo intent block here.\n",
            )
            scratch = _write_lf(
                root / ".scratch" / "session-x" / "note.md",
                "# Scratch Note\n\nNo intent block here.\n",
            )
            proc = _run_checker(
                ["--root", tmp, "--engine", "python", "--strict-intent", str(vendored), str(scratch)]
            )
            self.assertEqual(proc.returncode, 0, _combined(proc))

    def test_first_heading_is_intent_does_not_demand_nested_intent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            legacy_no_title = _write_lf(
                root / "shared" / "rules" / "legacy-intent-first.md",
                (
                    "## Intent\n\n"
                    "**Purpose**: Explain behavior. **Scope**: Only this. **Audience**: Devs.\n"
                ),
            )
            proc_warn = _run_checker(
                ["--root", tmp, "--engine", "python", "--check-intent", str(legacy_no_title)]
            )
            self.assertEqual(proc_warn.returncode, 0, _combined(proc_warn))
            self.assertIn("[WARN]", _combined(proc_warn))
            self.assertIn("INTENT002", _combined(proc_warn))
            self.assertNotIn("INTENT001", _combined(proc_warn))
            self.assertNotIn("### Intent", _combined(proc_warn))

            proc_strict = _run_checker(
                ["--root", tmp, "--engine", "python", "--strict-intent", str(legacy_no_title)]
            )
            self.assertEqual(proc_strict.returncode, 1, _combined(proc_strict))
            self.assertIn("[ERROR]", _combined(proc_strict))
            self.assertIn("INTENT002", _combined(proc_strict))
            self.assertNotIn("### Intent", _combined(proc_strict))

            structured_no_title = _write_lf(
                root / "shared" / "rules" / "structured-intent-first.md",
                (
                    "## Intent\n\n"
                    "### Purpose\n\nExplain behavior.\n\n"
                    "### Scope\n\nOnly this.\n\n"
                    "### Audience\n\nDevs.\n"
                ),
            )
            proc_ok = _run_checker(
                ["--root", tmp, "--engine", "python", "--strict-intent", str(structured_no_title)]
            )
            self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))
            self.assertIn("0 error(s), 0 warning(s)", proc_ok.stdout)

            incomplete_no_title = _write_lf(
                root / "shared" / "rules" / "incomplete-intent-first.md",
                "## Intent\n\n### Purpose\n\nExplain behavior.\n",
            )
            proc_inc = _run_checker(
                ["--root", tmp, "--engine", "python", "--check-intent", str(incomplete_no_title)]
            )
            self.assertEqual(proc_inc.returncode, 1, _combined(proc_inc))
            self.assertIn("INTENT003", _combined(proc_inc))
            self.assertIn("Scope", _combined(proc_inc))
            self.assertIn("Audience", _combined(proc_inc))
            self.assertNotIn("### Intent", _combined(proc_inc))


class TestAsciiDiagrams(unittest.TestCase):
    """Verify ASCII diagram fence language, tab, alignment, and Unicode checks."""

    def test_aligned_multi_box_diagram_passes_cleanly(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _write_lf(
                root / "diagram.md",
                (
                    "# Diagram\n\n"
                    "```text\n"
                    "  +-------------+     +-------------+\n"
                    "  | Left Box    |     | Right Box   |\n"
                    "  +------+------+     +------+------+\n"
                    "         |                   |\n"
                    "         +---------+---------+\n"
                    "                   v\n"
                    "           +---------------+\n"
                    "           | Combined      |\n"
                    "           +---------------+\n"
                    "```\n"
                ),
            )
            proc = _run_checker(["--root", tmp, "--engine", "python", str(doc)])
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertIn("0 warning(s)", proc.stdout)

    def test_bare_fence_and_tabs_in_diagram_error(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bare = _write_lf(
                root / "bare.md",
                "# Bare\n\n```\n+-----+\n| hi  |\n+-----+\n```\n",
            )
            proc1 = _run_checker(["--root", tmp, "--engine", "python", str(bare)])
            self.assertEqual(proc1.returncode, 1, _combined(proc1))
            self.assertIn("MD040", _combined(proc1))

            tabbed = _write_lf(
                root / "tab.md",
                "# Tab\n\n```text\n+-----+\n|\thi\t|\n+-----+\n```\n",
            )
            proc2 = _run_checker(["--root", tmp, "--engine", "python", str(tabbed)])
            self.assertEqual(proc2.returncode, 1, _combined(proc2))
            self.assertIn("tab", _combined(proc2).lower())

    def test_misaligned_box_and_unicode_box_chars_warn_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            misaligned = _write_lf(
                root / "align.md",
                (
                    "# Align\n\n"
                    "```text\n"
                    "+----------+\n"
                    "| short  |\n"
                    "+--------+\n"
                    "```\n"
                ),
            )
            proc1 = _run_checker(["--root", tmp, "--engine", "python", str(misaligned)])
            self.assertEqual(proc1.returncode, 0, _combined(proc1))
            self.assertIn("[WARN]", _combined(proc1))
            self.assertIn("ASCII002", _combined(proc1))

            unicode_box = _write_lf(
                root / "uni.md",
                "# Uni\n\n```text\n┌─────┐\n│ hi  │\n└─────┘\n```\n",
            )
            proc2 = _run_checker(["--root", tmp, "--engine", "python", str(unicode_box)])
            self.assertEqual(proc2.returncode, 0, _combined(proc2))
            self.assertIn("[WARN]", _combined(proc2))
            self.assertIn("ASCII001", _combined(proc2))


class TestDupesCheck(unittest.TestCase):
    """Verify 12+ word cross-file duplicate prose detection and aitools exemptions."""

    DUP_12 = (
        "Alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima."
    )
    SHORT_11 = (
        "Alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo."
    )

    def test_detects_12_word_cross_file_dupe_and_ignores_11_words(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            a = _write_lf(root / "a.md", f"# A\n\n{self.DUP_12}\n")
            _write_lf(root / "b.md", f"# B\n\n{self.DUP_12}\n")
            proc = _run_checker(["--root", tmp, "--engine", "python", "--dupes", str(a)])
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn("DUPE001", _combined(proc))

            # 11-word sentence across two files must pass.
            _write_lf(root / "a.md", f"# A\n\n{self.SHORT_11}\n")
            _write_lf(root / "b.md", f"# B\n\n{self.SHORT_11}\n")
            proc_ok = _run_checker(["--root", tmp, "--engine", "python", "--dupes", str(a)])
            self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))

    def test_same_file_repetition_and_exempt_paths_ignored(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "scripts" / "vendored-skills.json",
                json.dumps({"sources": [{"id": "up", "skills": ["vskill"]}]}),
            )
            # Same file repeated twice + copies in exempt locations should NOT fail.
            _write_lf(root / "canon.md", f"# Canon\n\n{self.DUP_12}\n\n{self.DUP_12}\n")
            _write_lf(root / "RELEASE_NOTES.md", f"# Release Notes\n\n{self.DUP_12}\n")
            _write_lf(root / "deploy" / "d.md", f"# Deploy\n\n{self.DUP_12}\n")
            _write_lf(root / "harvesting" / "h.md", f"# Harvest\n\n{self.DUP_12}\n")
            _write_lf(root / ".scratch" / "s.md", f"# Scratch\n\n{self.DUP_12}\n")
            _write_lf(root / ".aitools" / "x.md", f"# Internal\n\n{self.DUP_12}\n")
            _write_lf(root / ".cursor" / "rules" / "r.mdc", f"## Rule\n\n{self.DUP_12}\n")
            _write_lf(
                root / "shared" / "skills" / "vskill" / "SKILL.md",
                f"# Vendored\n\n{self.DUP_12}\n",
            )
            proc = _run_checker(["--root", tmp, "--engine", "python", "--all"])
            self.assertEqual(proc.returncode, 0, _combined(proc))

    def test_scoped_target_filters_unrelated_dupes_and_standalone_dupes_scans_all(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(root / "dup1.md", f"# D1\n\n{self.DUP_12}\n")
            _write_lf(root / "dup2.md", f"# D2\n\n{self.DUP_12}\n")
            clean = _write_lf(root / "clean.md", "# Clean\n\nUnique short sentence.\n")

            # Checking only clean.md with --dupes must NOT fail on dup1/dup2.
            proc_scoped = _run_checker(
                ["--root", tmp, "--engine", "python", "--dupes", str(clean)]
            )
            self.assertEqual(proc_scoped.returncode, 0, _combined(proc_scoped))

            # Standalone --dupes --root <dir> checks the whole non-exempt corpus.
            proc_standalone = _run_checker(["--root", tmp, "--dupes"])
            self.assertEqual(proc_standalone.returncode, 1, _combined(proc_standalone))
            self.assertIn("DUPE001", _combined(proc_standalone))


class TestInstructionsAdvisory(unittest.TestCase):
    """Verify --instructions is strictly WARN-only and respects exclusions."""

    def test_flags_boosters_and_negated_openings_as_warn_exit_zero(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _write_lf(
                root / "guide.md",
                (
                    "# Guide\n\n"
                    "Agents MUST verify outputs.\n\n"
                    "Do not skip tests.\n"
                ),
            )
            proc = _run_checker(["--root", tmp, "--engine", "python", "--instructions", str(doc)])
            self.assertEqual(proc.returncode, 0, _combined(proc))
            out = _combined(proc)
            self.assertIn("[WARN]", out)
            self.assertIn("INSTR001", out)
            self.assertIn("INSTR002", out)

    def test_skips_code_quotes_blockquotes_and_rationalization_tables(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _write_lf(
                root / "guide.md",
                (
                    "---\n"
                    "name: guide\n"
                    "description: Use when MUST NEVER Do not appears in frontmatter.\n"
                    "---\n\n"
                    "# Guide\n\n"
                    "Use `MUST` in code and \"NEVER skip\" in quotes.\n\n"
                    "<!-- Do not warn on MUST inside HTML comments. -->\n\n"
                    "> NEVER warn on blockquotes.\n\n"
                    "```text\n"
                    "MUST NEVER Do not\n"
                    "```\n\n"
                    "## Common rationalizations\n\n"
                    "| Excuse | Reality |\n"
                    "| --- | --- |\n"
                    "| Never happens | Do not rationalize MUST rules. |\n"
                ),
            )
            proc = _run_checker(["--root", tmp, "--engine", "python", "--instructions", str(doc)])
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertIn("0 warning(s)", proc.stdout)


class TestGitTargetsAndMacosMeta(unittest.TestCase):
    """Verify --staged, --base, --all macOS skip, and --check-macos-meta."""

    def test_staged_empty_and_non_empty(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _init_git_repo(repo)
            _write_lf(repo / "README.md", "# Init\n\nClean.\n")
            _git(repo, "add", "README.md")
            _git(repo, "commit", "-m", "init")

            # Nothing staged -> exit 0, 0 file(s) checked.
            proc_empty = _run_checker(["--root", tmp, "--engine", "python", "--staged"])
            self.assertEqual(proc_empty.returncode, 0, _combined(proc_empty))
            self.assertIn("0 file(s) checked", proc_empty.stdout)

            # Stage a bad markdown file -> exit 1.
            _write_lf(repo / "bad.md", "# Bad\n\n### Skipped\n")
            _git(repo, "add", "bad.md")
            proc_bad = _run_checker(["--root", tmp, "--engine", "python", "--staged"])
            self.assertEqual(proc_bad.returncode, 1, _combined(proc_bad))
            self.assertIn("MD001", _combined(proc_bad))

    def test_base_ref_diff_and_invalid_ref(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _init_git_repo(repo)
            _write_lf(repo / "legacy-bad.md", "# Legacy\n\n### Skipped H2\n")
            _git(repo, "add", "legacy-bad.md")
            _git(repo, "commit", "-m", "base with legacy debt")

            _git(repo, "checkout", "-b", "feature/doc")
            # No changes yet vs main -> 0 files checked, exit 0 (ignores legacy-bad.md).
            proc_zero = _run_checker(["--root", tmp, "--engine", "python", "--base", "main"])
            self.assertEqual(proc_zero.returncode, 0, _combined(proc_zero))
            self.assertIn("0 file(s) checked", proc_zero.stdout)

            # Add clean file on branch -> exit 0, 1 file checked.
            _write_lf(repo / "new.md", _clean_doc())
            _git(repo, "add", "new.md")
            _git(repo, "commit", "-m", "add clean doc")

            # Advance main independently with an invalid file; --base main on branch must ignore it.
            _git(repo, "checkout", "main")
            _write_lf(repo / "main-only-bad.md", "# Main Bad\n\n### Skipped H2\n")
            _git(repo, "add", "main-only-bad.md")
            _git(repo, "commit", "-m", "advance main")
            _git(repo, "checkout", "feature/doc")

            proc_clean = _run_checker(
                ["--root", tmp, "--engine", "python", "--base", "main", "--check-intent"]
            )
            self.assertEqual(proc_clean.returncode, 0, _combined(proc_clean))
            self.assertIn("1 file(s) checked", proc_clean.stdout)

            # Invalid --base ref -> exit 2.
            proc_invalid = _run_checker(["--root", tmp, "--base", "no-such-ref-xyz"])
            self.assertEqual(proc_invalid.returncode, 2, _combined(proc_invalid))

    def test_macos_metadata_skipped_in_walk_and_caught_when_tracked(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _init_git_repo(repo)
            _write_lf(repo / "clean.md", "# Clean\n\nBody.\n")
            # Untracked macOS metadata files must be skipped during --all walk.
            (repo / ".DS_Store").write_bytes(b"\x00\x01binary")
            (repo / "._clean.md").write_bytes(b"\x00\x05appledouble")
            _git(repo, "add", "clean.md")
            _git(repo, "commit", "-m", "init")

            proc_walk = _run_checker(["--root", tmp, "--engine", "python", "--all", "--check-macos-meta"])
            self.assertEqual(proc_walk.returncode, 0, _combined(proc_walk))

            # Now force-track .DS_Store -> --check-macos-meta MUST fail with META001.
            _git(repo, "add", "-f", ".DS_Store")
            proc_meta = _run_checker(["--root", tmp, "--check-macos-meta"])
            self.assertEqual(proc_meta.returncode, 1, _combined(proc_meta))
            self.assertIn("META001", _combined(proc_meta))


class TestEngineSelection(unittest.TestCase):
    """Verify --engine auto|python|cli2 behavior."""

    def test_engine_cli2_missing_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _write_lf(root / "a.md", "# Clean\n\nBody.\n")
            env = dict(os.environ)
            env["PATH"] = str(root / "empty-bin")
            proc = _run_checker(["--root", tmp, "--engine", "cli2", str(doc)], env=env)
            self.assertEqual(proc.returncode, 2, _combined(proc))

    def test_engine_auto_and_cli2_delegate_and_keep_native_checks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_bin = root / "bin"
            # Fake cli2 returns exit 0 for MD*, while doc has a broken relative link.
            _create_fake_cli2(fake_bin, exit_code=0, stdout_msg="FAKE_CLI2_OK")
            doc = _write_lf(root / "a.md", "# Clean\n\nSee [broken](missing.md).\n")
            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            proc_auto = _run_checker(["--root", tmp, "--engine", "auto", str(doc)], env=env)
            self.assertEqual(proc_auto.returncode, 1, _combined(proc_auto))
            # Python-native link check MUST still run in auto/cli2 mode.
            self.assertIn("LINK001", _combined(proc_auto))

            # Fake cli2 returns exit 1 -> propagates MD* failure in --engine cli2.
            _create_fake_cli2(fake_bin, exit_code=1, stdout_msg="a.md:1 MD001 fake failure")
            clean = _write_lf(root / "clean.md", "# Clean\n\nBody.\n")
            proc_cli2 = _run_checker(["--root", tmp, "--engine", "cli2", str(clean)], env=env)
            self.assertEqual(proc_cli2.returncode, 1, _combined(proc_cli2))
            self.assertIn("[ERROR] a.md:1 MD001: fake failure", _combined(proc_cli2))

            # --engine python ignores fake cli2 on PATH and passes clean.md!
            proc_py = _run_checker(["--root", tmp, "--engine", "python", str(clean)], env=env)
            self.assertEqual(proc_py.returncode, 0, _combined(proc_py))

            # Repo-local .markdownlint-cli2.jsonc is passed via --config when present.
            repo_cfg = _write_lf(root / ".markdownlint-cli2.jsonc", '{"config": {"default": true}}\n')
            cfg_cap = root / "repo-cfg-capture.json"
            _create_fake_cli2(fake_bin, exit_code=1, stdout_msg="CFG_CHECK", capture_file=cfg_cap)
            proc_cfg = _run_checker(["--root", tmp, "--engine", "cli2", str(clean)], env=env)
            self.assertEqual(proc_cfg.returncode, 1, _combined(proc_cfg))
            captured_cfg = json.loads(cfg_cap.read_text(encoding="utf-8"))
            self.assertIn("--config", captured_cfg["argv"])
            cfg_idx = captured_cfg["argv"].index("--config")
            self.assertEqual(Path(captured_cfg["argv"][cfg_idx + 1]).resolve(), repo_cfg.resolve())

            # cli2 exiting 2 propagates tool error exit 2.
            _create_fake_cli2(fake_bin, exit_code=2, stdout_msg="fatal config error")
            proc_err = _run_checker(["--root", tmp, "--engine", "cli2", str(clean)], env=env)
            self.assertEqual(proc_err.returncode, 2, _combined(proc_err))

    def test_cli2_parses_diagnostics_ignores_banners_prefixes_colon_and_disables_md060(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_bin = root / "bin"
            cap_file = root / "cli2-capture.json"
            banner = (
                "markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\n"
                "Finding: :sub/doc.md\n"
                "Linting: 1 file\n"
                "Summary: 2 issues in 1 file"
            )
            diags = (
                "sub\\doc.md:3:1 error MD001/heading-increment "
                "Heading levels should only increment by one level at a time\n"
                "sub/doc.md:7 MD013/line-length Line length [Expected: 80; Actual: 95]"
            )
            _create_fake_cli2(
                fake_bin,
                exit_code=1,
                stdout_msg=banner,
                stderr_msg=diags,
                capture_file=cap_file,
            )
            doc = _write_lf(root / "sub" / "doc.md", "# Clean\n\nBody.\n")
            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            proc = _run_checker(["--root", tmp, "--engine", "cli2", str(doc)], env=env)
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn(
                "[ERROR] sub/doc.md:3 MD001: Heading levels should only increment by one level at a time",
                proc.stdout,
            )
            self.assertIn(
                "[ERROR] sub/doc.md:7 MD013: Line length [Expected: 80; Actual: 95]",
                proc.stdout,
            )
            self.assertIn("2 error(s), 0 warning(s)", proc.stdout)
            self.assertNotIn("MD_CLI2", proc.stdout)
            self.assertNotIn("Summary:", proc.stdout)

            captured = json.loads(cap_file.read_text(encoding="utf-8"))
            self.assertIn(":sub/doc.md", captured["argv"])
            self.assertIsNotNone(captured["config"])
            self.assertIs(captured["config"]["config"].get("MD060"), False)

    def test_cli2_enforces_bom_and_crlf_and_avoids_duplicate_md010_md040(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_bin = root / "bin"
            cap_file = root / "cli2-capture.json"
            _create_fake_cli2(
                fake_bin,
                exit_code=0,
                stdout_msg="markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\nSummary: 0 issues",
                capture_file=cap_file,
            )
            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            bom_file = root / "bom.md"
            bom_file.write_bytes(b"\xef\xbb\xbf# Clean\n\nBody.\n")
            proc_bom = _run_checker(["--root", tmp, "--engine", "cli2", str(bom_file)], env=env)
            self.assertEqual(proc_bom.returncode, 1, _combined(proc_bom))
            self.assertIn("MD047", proc_bom.stdout)
            self.assertIn("BOM", proc_bom.stdout)

            crlf_file = root / "crlf.md"
            crlf_file.write_bytes(b"# Clean\r\n\r\nBody.\r\n")
            proc_crlf = _run_checker(["--root", tmp, "--engine", "cli2", str(crlf_file)], env=env)
            self.assertEqual(proc_crlf.returncode, 1, _combined(proc_crlf))
            self.assertIn("MD047", proc_crlf.stdout)
            self.assertIn("CRLF", proc_crlf.stdout)

            # Diagram with bare fence (line 3) and hard tab (line 5) reported by cli2 must NOT duplicate.
            diag_file = _write_lf(
                root / "diag.md",
                "# Diag\n\n```\n+-----+\n|\thi\t|\n+-----+\n```\n",
            )
            _create_fake_cli2(
                fake_bin,
                exit_code=1,
                stdout_msg="markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\nSummary: 2 issues in 1 file",
                stderr_msg=(
                    "diag.md:3 error MD040/fenced-code-language Fenced code blocks should have a language specified\n"
                    "diag.md:5:2 error MD010/no-hard-tabs Hard tabs [Column: 2]"
                ),
                capture_file=cap_file,
            )
            proc_diag = _run_checker(["--root", tmp, "--engine", "cli2", str(diag_file)], env=env)
            self.assertEqual(proc_diag.returncode, 1, _combined(proc_diag))
            md040_lines = [ln for ln in proc_diag.stdout.splitlines() if " MD040:" in ln]
            md010_lines = [ln for ln in proc_diag.stdout.splitlines() if " MD010:" in ln]
            self.assertEqual(len(md040_lines), 1, proc_diag.stdout)
            self.assertEqual(len(md010_lines), 1, proc_diag.stdout)

    def test_cli2_fallback_ignores_banner_lines_when_zero_diagnostics_parsed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_bin = root / "bin"
            cap_file = root / "cli2-capture.json"
            _create_fake_cli2(
                fake_bin,
                exit_code=1,
                stdout_msg=(
                    "markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\n"
                    "Finding: :clean.md\n"
                    "Linting: 1 file\n"
                    "Summary: 1 issue in 1 file"
                ),
                stderr_msg="Unstructured error line",
                capture_file=cap_file,
            )
            clean = _write_lf(root / "clean.md", "# Clean\n\nBody.\n")
            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            proc = _run_checker(["--root", tmp, "--engine", "cli2", str(clean)], env=env)
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn("MD_CLI2: Unstructured error line", proc.stdout)
            self.assertIn("1 error(s), 0 warning(s)", proc.stdout)

    def test_cli2_parses_multi_alias_rules_and_retains_unmatched_errors_alongside_parsed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_bin = root / "bin"
            cap_file = root / "cli2-capture.json"
            _create_fake_cli2(
                fake_bin,
                exit_code=1,
                stdout_msg=(
                    "markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\n"
                    "Finding: :docs/multi.md\n"
                    "Linting: 1 file\n"
                    "Summary: 4 issues in 1 file"
                ),
                stderr_msg=(
                    "docs/multi.md:1 error MD041/first-line-heading/first-line-h1 "
                    "First line in a file should be a top-level heading\n"
                    "docs/multi.md:4 error MD001/heading-increment "
                    "Heading levels should only increment by one level at a time\n"
                    "docs/multi.md:7 error MD025/single-title/single-h1 "
                    "Multiple top-level headings in the same document\n"
                    "docs/multi.md:9 error CUSTOM001 Custom plugin rule failed"
                ),
                capture_file=cap_file,
            )
            doc = _write_lf(root / "docs" / "multi.md", "# Clean\n\nBody.\n")
            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            proc = _run_checker(["--root", tmp, "--engine", "cli2", str(doc)], env=env)
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn(
                "[ERROR] docs/multi.md:1 MD041: First line in a file should be a top-level heading",
                proc.stdout,
            )
            self.assertIn(
                "[ERROR] docs/multi.md:4 MD001: Heading levels should only increment by one level at a time",
                proc.stdout,
            )
            self.assertIn(
                "[ERROR] docs/multi.md:7 MD025: Multiple top-level headings in the same document",
                proc.stdout,
            )
            self.assertIn(
                "[ERROR] <markdownlint-cli2> MD_CLI2: docs/multi.md:9 error CUSTOM001 Custom plugin rule failed",
                proc.stdout,
            )
            self.assertIn("4 error(s), 0 warning(s)", proc.stdout)

    def test_cli2_external_file_relative_path_deduplicates_md010(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            root = base / "repo"
            root.mkdir()
            fake_bin = base / "bin"
            cap_file = base / "cli2-capture.json"
            ext_doc = _write_lf(
                base / "external" / "ext-tab.md",
                "# External\n\n```text\n+-----+\n|\thi\t|\n+-----+\n```\n",
            )
            _create_fake_cli2(
                fake_bin,
                exit_code=1,
                stdout_msg="markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\nSummary: 1 issue in 1 file",
                stderr_msg="../external/ext-tab.md:5:2 error MD010/no-hard-tabs Hard tabs [Column: 2]",
                capture_file=cap_file,
            )
            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            proc = _run_checker(["--root", str(root), "--engine", "cli2", str(ext_doc)], env=env)
            self.assertEqual(proc.returncode, 1, _combined(proc))
            md010_lines = [ln for ln in proc.stdout.splitlines() if " MD010:" in ln]
            self.assertEqual(len(md010_lines), 1, proc.stdout)
            self.assertIn(ext_doc.resolve().as_posix(), md010_lines[0])


class TestExplicitPathResolution(unittest.TestCase):
    """Verify --root precedence for relative positional files and --help documentation."""

    def test_explicit_root_resolves_relative_file_before_cwd_both_directions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            cwd_dir = base / "cwd-checkout"
            root_dir = base / "worktree-root"

            # Direction 1: CWD has bad file, --root has clean file -> MUST pass (exit 0).
            _write_lf(cwd_dir / "doc.md", "# Bad\n\n### Skipped H2\n")
            _write_lf(root_dir / "doc.md", _clean_doc())
            proc_pass = _run_checker(
                ["--root", str(root_dir), "--engine", "python", "--check-intent", "doc.md"],
                cwd=cwd_dir,
            )
            self.assertEqual(proc_pass.returncode, 0, _combined(proc_pass))
            self.assertIn("0 error(s)", proc_pass.stdout)

            # Direction 2: CWD has clean file, --root has bad file -> MUST fail (exit 1).
            _write_lf(cwd_dir / "doc.md", _clean_doc())
            _write_lf(root_dir / "doc.md", "# Bad\n\n### Skipped H2\n")
            proc_fail = _run_checker(
                ["--root", str(root_dir), "--engine", "python", "doc.md"],
                cwd=cwd_dir,
            )
            self.assertEqual(proc_fail.returncode, 1, _combined(proc_fail))
            self.assertIn("MD001", _combined(proc_fail))

    def test_explicit_root_keeps_is_under_root_exemptions_intact(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            cwd_dir = base / "cwd-checkout"
            root_dir = base / "worktree-root"
            _write_lf(
                root_dir / "scripts" / "vendored-skills.json",
                json.dumps({"sources": [{"id": "up", "skills": ["vendor-one"]}]}),
            )
            # Identical relative path exists in BOTH CWD and --root, with no Intent block.
            _write_lf(
                cwd_dir / "shared" / "skills" / "vendor-one" / "SKILL.md",
                "# Vendored\n\nNo intent here.\n",
            )
            _write_lf(
                root_dir / "shared" / "skills" / "vendor-one" / "SKILL.md",
                "# Vendored\n\nNo intent here.\n",
            )
            proc = _run_checker(
                [
                    "--root",
                    str(root_dir),
                    "--engine",
                    "python",
                    "--strict-intent",
                    "shared/skills/vendor-one/SKILL.md",
                ],
                cwd=cwd_dir,
            )
            self.assertEqual(proc.returncode, 0, _combined(proc))

    def test_explicit_root_falls_back_to_cwd_and_omitted_root_keeps_cwd_first(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            cwd_dir = base / "cwd-only"
            root_dir = base / "repo"
            root_dir.mkdir()
            _init_git_repo(root_dir)
            _write_lf(cwd_dir / "fallback.md", "# Clean\n\nBody.\n")
            proc_fb = _run_checker(
                ["--root", str(root_dir), "--engine", "python", "fallback.md"],
                cwd=cwd_dir,
            )
            self.assertEqual(proc_fb.returncode, 0, _combined(proc_fb))

            # Omitted --root: CWD is a subdir inside git repo; CWD file wins over repo-root file.
            _write_lf(root_dir / "same.md", "# Bad Root\n\n### Skipped H2\n")
            _write_lf(root_dir / "sub" / "same.md", "# Clean Subdir\n\nBody.\n")
            proc_cwd = _run_checker(
                ["--engine", "python", "same.md"],
                cwd=root_dir / "sub",
            )
            self.assertEqual(proc_cwd.returncode, 0, _combined(proc_cwd))

    def test_help_documents_relative_resolution_and_exemptions(self) -> None:
        proc = _run_checker(["--help"])
        self.assertEqual(proc.returncode, 0, _combined(proc))
        out = proc.stdout
        self.assertIn("RELEASE_NOTES.md", out)
        self.assertIn("vendored-skills.json", out)
        self.assertIn("CWD", out)
        self.assertRegex(out, r"--root.*CWD|CWD.*--root")


class TestAutoScanAndReleaseNotesExemptions(unittest.TestCase):
    """Verify vendored skills and RELEASE_NOTES.md exemptions across auto-scan and explicit runs."""

    def test_vendored_skills_and_release_notes_skipped_by_staged_base_and_all(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _init_git_repo(repo)
            _write_lf(
                repo / "scripts" / "vendored-skills.json",
                json.dumps({"sources": [{"id": "up", "skills": ["vendor-one"]}]}),
            )
            _write_lf(repo / "README.md", _clean_doc("Readme"))
            _git(repo, "add", "scripts/vendored-skills.json", "README.md")
            _git(repo, "commit", "-m", "init")

            _git(repo, "checkout", "-b", "feature/vendor-and-changelog")
            long_line = "word " * 25 + "end."
            _write_lf(
                repo / "shared" / "skills" / "vendor-one" / "SKILL.md",
                f"## No H1 Upstream\n\n{long_line}\n",
            )
            _write_lf(
                repo / "shared" / "skills" / "vendor-one" / "references" / "deep.md",
                "# Deep\n\n### Skipped H2\n",
            )
            _write_lf(
                repo / "RELEASE_NOTES.md",
                f"# Release Notes\n\n### Skipped H2\n\n{long_line}\n",
            )
            _git(
                repo,
                "add",
                "shared/skills/vendor-one/SKILL.md",
                "shared/skills/vendor-one/references/deep.md",
                "RELEASE_NOTES.md",
            )

            proc_staged = _run_checker(
                ["--root", tmp, "--engine", "python", "--staged", "--check-intent"]
            )
            self.assertEqual(proc_staged.returncode, 0, _combined(proc_staged))
            self.assertIn("0 file(s) checked", proc_staged.stdout)

            _git(repo, "commit", "-m", "sync vendored skill and update release notes")
            proc_base = _run_checker(
                ["--root", tmp, "--engine", "python", "--base", "main", "--check-intent"]
            )
            self.assertEqual(proc_base.returncode, 0, _combined(proc_base))
            self.assertIn("0 file(s) checked", proc_base.stdout)

            proc_all = _run_checker(
                ["--root", tmp, "--engine", "python", "--all", "--check-intent"]
            )
            self.assertEqual(proc_all.returncode, 0, _combined(proc_all))
            self.assertIn("1 file(s) checked", proc_all.stdout)

    def test_explicit_release_notes_checks_md_rules_while_exempting_intent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(root / "RELEASE_NOTES.md", "# Release Notes\n\n## v1.0.0\n\nClean entry.\n")
            proc_ok = _run_checker(
                ["--root", tmp, "--engine", "python", "--strict-intent", "RELEASE_NOTES.md"]
            )
            self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))
            self.assertIn("0 error(s)", proc_ok.stdout)

            _write_lf(root / "RELEASE_NOTES.md", "# Release Notes\n\n### Skipped H2\n")
            proc_bad = _run_checker(
                ["--root", tmp, "--engine", "python", "--strict-intent", "RELEASE_NOTES.md"]
            )
            self.assertEqual(proc_bad.returncode, 1, _combined(proc_bad))
            self.assertIn("MD001", proc_bad.stdout)
            self.assertNotIn("INTENT001", proc_bad.stdout)


class TestRealRepoDogfood(unittest.TestCase):
    """Sanity-check real aitools Markdown docs exit 0 with zero false positives."""

    def test_shape_md_passes_check_intent(self) -> None:
        shape_md = REPO_ROOT / "shared" / "skills" / "intent-writing" / "references" / "shape.md"
        self.assertTrue(shape_md.is_file(), f"Missing {shape_md}")
        proc = _run_checker(
            ["--root", str(REPO_ROOT), "--engine", "python", "--check-intent", str(shape_md)]
        )
        self.assertEqual(proc.returncode, 0, _combined(proc))
        self.assertIn("0 error(s)", proc.stdout)


def _extract_lines_between(text: str, start_re: str, end_re: str) -> str | None:
    """Return lines from first line matching start_re up to (excluding) first line matching end_re."""
    lines = text.replace("\r\n", "\n").splitlines()
    start_idx: int | None = None
    for idx, line in enumerate(lines):
        if start_idx is None:
            if re.search(start_re, line):
                start_idx = idx
        elif re.search(end_re, line):
            return "\n".join(lines[start_idx:idx]) + "\n"
    return None


class TestPreCommitStep22Wiring(unittest.TestCase):
    """Static parity and live isolated execution tests for check-pre-commit.{sh,ps1} Step 22."""

    SH_SCRIPT = REPO_ROOT / "scripts" / "check-pre-commit.sh"
    PS1_SCRIPT = REPO_ROOT / "scripts" / "check-pre-commit.ps1"

    def test_static_parity_shim_filter_bom_crlf_and_no_fix_advice(self) -> None:
        sh_text = self.SH_SCRIPT.read_text(encoding="utf-8")
        ps1_bytes = self.PS1_SCRIPT.read_bytes()
        ps1_text = ps1_bytes.decode("utf-8")

        # .ps1 raw-byte hygiene: zero UTF-8 BOM and strict CRLF endings.
        self.assertFalse(
            ps1_bytes.startswith(b"\xef\xbb\xbf"),
            "scripts/check-pre-commit.ps1 must not have a UTF-8 BOM",
        )
        self.assertIn(b"\r\n", ps1_bytes, "scripts/check-pre-commit.ps1 must use CRLF line endings")
        bare_lf = re.search(rb"(?<!\r)\n", ps1_bytes)
        self.assertIsNone(bare_lf, "scripts/check-pre-commit.ps1 contains bare LF line endings")

        # Both twins have Step 22 sections.
        sh_sec22 = _extract_lines_between(sh_text, r"^# 22\. ", r"^# Summary \+ exit")
        ps1_sec22 = _extract_lines_between(ps1_text, r"^# 22\. ", r"^# Summary \+ exit")
        self.assertIsNotNone(sh_sec22, "Step 22 section missing in scripts/check-pre-commit.sh")
        self.assertIsNotNone(ps1_sec22, "Step 22 section missing in scripts/check-pre-commit.ps1")
        assert sh_sec22 is not None and ps1_sec22 is not None

        # Case-insensitive .md matching parity in .sh.
        self.assertRegex(
            sh_sec22,
            r"grep\s+-i\s+'\\\.md\$'",
            "check-pre-commit.sh Step 22 must match .md case-insensitively (grep -i '\\.md$')",
        )

        # Zero --fix / -Fix advice in Step 22 step outputs (parity with test-pre-commit-steps3-10).
        for line in sh_sec22.splitlines():
            if not line.lstrip().startswith("#") and re.search(r"\bstep_\w+\b", line):
                self.assertNotIn("--fix", line.lower(), f"Unexpected --fix in Step 22: {line}")
        for line in ps1_sec22.splitlines():
            if not line.lstrip().startswith("#") and re.search(r"\bStep\w+\b", line):
                self.assertNotIn("-fix", line.lower(), f"Unexpected -Fix in Step 22: {line}")

        # .ps1 Python discovery ($python18 and $python20) must use Get-Command -All -CommandType Application
        # and filter WindowsApps|System32|Sysnative shims.
        ps1_sec18 = _extract_lines_between(ps1_text, r"^# 18\. ", r"^# 20\. ")
        ps1_sec20 = _extract_lines_between(ps1_text, r"^# 20\. ", r"^# 21\. ")
        self.assertIsNotNone(ps1_sec18)
        self.assertIsNotNone(ps1_sec20)
        assert ps1_sec18 is not None and ps1_sec20 is not None
        for label, block in (("Step 18 ($python18)", ps1_sec18), ("Step 20 ($python20)", ps1_sec20)):
            self.assertIn(
                "-All",
                block,
                f"{label} in check-pre-commit.ps1 must pass -All to Get-Command",
            )
            self.assertIn(
                "-CommandType Application",
                block,
                f"{label} in check-pre-commit.ps1 must pass -CommandType Application",
            )
            self.assertIn(
                "WindowsApps|System32|Sysnative",
                block,
                f"{label} in check-pre-commit.ps1 must skip WindowsApps|System32|Sysnative shims",
            )

    def _run_step22_isolated(
        self,
        repo: Path,
        work_tmp: Path,
        *,
        prepend_path: list[Path] | None = None,
    ) -> tuple[subprocess.CompletedProcess[str], list[str]]:
        """Execute the real Step 22 section from .sh (POSIX) or .ps1 (Windows) in isolation."""
        shutil.copy2(SCRIPT_PATH, repo / "scripts" / "check-markdown.py")
        iso_home = work_tmp / "iso-home"
        iso_home.mkdir(parents=True, exist_ok=True)
        rec_file = work_tmp / "step22.rec"
        if rec_file.exists():
            rec_file.unlink()

        env = dict(os.environ)
        env["HOME"] = str(iso_home)
        env["USERPROFILE"] = str(iso_home)
        env["STEP_REPO"] = str(repo)
        env["STEP_REC"] = str(rec_file)
        path_parts = [str(p) for p in (prepend_path or [])]
        path_parts.append(str(Path(sys.executable).parent))
        if env.get("PATH"):
            path_parts.append(env["PATH"])
        env["PATH"] = os.pathsep.join(path_parts)

        if sys.platform != "win32":
            sh_text = self.SH_SCRIPT.read_text(encoding="utf-8")
            sec22 = _extract_lines_between(sh_text, r"^# 22\. ", r"^# Summary \+ exit")
            self.assertIsNotNone(sec22)
            assert sec22 is not None
            sec_file = work_tmp / "step22-sec.sh"
            _write_lf(sec_file, sec22)
            runner = work_tmp / "run-step22.sh"
            _write_lf(
                runner,
                (
                    "set -euo pipefail\n"
                    'BOLD=""\n'
                    'RESET=""\n'
                    'step_pass() { printf "PASS %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_fail() { printf "FAIL %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_warn() { printf "WARN %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_skip() { printf "SKIP %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'REPO_ROOT="$STEP_REPO"\n'
                    f'PYTHON20="{sys.executable}"\n'
                    'cd "$REPO_ROOT"\n'
                    'STAGED_FILES=$(git diff --cached --name-only --diff-filter=ACMR 2>/dev/null || true)\n'
                    f'. "{sec_file}"\n'
                ),
            )
            bash_exe = shutil.which("bash") or "/bin/bash"
            proc = subprocess.run(
                [bash_exe, str(runner)],
                env=env,
                capture_output=True,
                timeout=30,
                check=False,
            )
        else:
            pwsh_exe = shutil.which("pwsh")
            self.assertIsNotNone(pwsh_exe, "pwsh is required on Windows to test check-pre-commit.ps1")
            assert pwsh_exe is not None
            ps1_text = self.PS1_SCRIPT.read_text(encoding="utf-8")
            py20_block = _extract_lines_between(ps1_text, r"^\$python20 = \$null", r"^if \(-not \$python20\)")
            sec22 = _extract_lines_between(ps1_text, r"^# 22\. ", r"^# Summary \+ exit")
            self.assertIsNotNone(py20_block)
            self.assertIsNotNone(sec22)
            assert py20_block is not None and sec22 is not None
            runner = work_tmp / "run-step22.ps1"
            _write_lf(
                runner,
                (
                    '$ErrorActionPreference = "Stop"\n'
                    '$script:RepoRoot = $env:STEP_REPO\n'
                    'function StepPass([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "PASS $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'function StepFail([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "FAIL $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'function StepWarn([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "WARN $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'function StepSkip([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "SKIP $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'Set-Location $script:RepoRoot\n'
                    '$stagedRaw = (& git diff --cached --name-only --diff-filter=ACMR) -join "`n"\n'
                    '$stagedFiles = @()\n'
                    'if ($stagedRaw) { $stagedFiles = @($stagedRaw -split "`n" | Where-Object { $_ }) }\n'
                    f"{py20_block}\n"
                    f"{sec22}\n"
                ),
            )
            proc = subprocess.run(
                [pwsh_exe, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(runner)],
                env=env,
                capture_output=True,
                timeout=30,
                check=False,
            )

        res = subprocess.CompletedProcess(
            args=proc.args,
            returncode=proc.returncode,
            stdout=proc.stdout.decode("utf-8", errors="replace"),
            stderr=proc.stderr.decode("utf-8", errors="replace"),
        )
        records = (
            [ln.strip() for ln in rec_file.read_text(encoding="utf-8").splitlines() if ln.strip()]
            if rec_file.is_file()
            else []
        )
        return res, records

    def test_step22_live_skip_pass_warn_fail_and_exemptions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            repo = base / "repo"
            repo.mkdir()
            (repo / "scripts").mkdir()
            _init_git_repo(repo)
            _write_lf(
                repo / "scripts" / "vendored-skills.json",
                json.dumps({"sources": [{"id": "up", "skills": ["vendor-one"]}]}),
            )
            _write_lf(repo / "README.md", _clean_doc("Init"))
            _git(repo, "add", "scripts/vendored-skills.json", "README.md")
            _git(repo, "commit", "-m", "init")

            # 1. SKIP: non-.md file staged.
            _write_lf(repo / "notes.txt", "hello\n")
            _git(repo, "add", "notes.txt")
            proc, recs = self._run_step22_isolated(repo, base / "case-skip")
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertEqual(recs, ["SKIP 22 Markdown lint|no .md staged"])
            _git(repo, "reset", "--", "notes.txt")

            # 2. PASS: clean .md file staged.
            _write_lf(repo / "docs" / "clean.md", _clean_doc("Clean"))
            _git(repo, "add", "docs/clean.md")
            proc, recs = self._run_step22_isolated(repo, base / "case-pass")
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertEqual(recs, ["PASS 22 Markdown lint|staged .md files clean"])
            _git(repo, "reset", "--", "docs/clean.md")

            # 3. WARN: legacy inline **Intent**: block triggers [WARN] INTENT002 (exit 0 -> StepWarn).
            _write_lf(
                repo / "docs" / "legacy.md",
                "# Legacy\n\n**Intent**: **Purpose**: P. **Scope**: S. **Audience**: A.\n",
            )
            _git(repo, "add", "docs/legacy.md")
            proc, recs = self._run_step22_isolated(repo, base / "case-warn")
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertEqual(len(recs), 1, recs)
            self.assertTrue(recs[0].startswith("WARN 22 Markdown lint|"), recs)
            self.assertIn("INTENT002", _combined(proc))
            _git(repo, "reset", "--", "docs/legacy.md")

            # 4. FAIL: MD* error + missing Intent (also using uppercase .MD to verify case-insensitive match).
            _write_lf(repo / "docs" / "BROKEN.MD", "# Broken\n\n### Skipped H2\n")
            _git(repo, "add", "docs/BROKEN.MD")
            proc, recs = self._run_step22_isolated(repo, base / "case-fail")
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertEqual(len(recs), 1, recs)
            self.assertTrue(recs[0].startswith("FAIL 22 Markdown lint|"), recs)
            self.assertIn("MD001", _combined(proc))
            self.assertIn("INTENT001", _combined(proc))
            _git(repo, "reset", "--", "docs/BROKEN.MD")

            # 5. Vendored skill + RELEASE_NOTES.md skip -> PASS 22.
            long_line = "word " * 25 + "end."
            _write_lf(
                repo / "shared" / "skills" / "vendor-one" / "SKILL.md",
                f"## Upstream No H1\n\n{long_line}\n",
            )
            _write_lf(
                repo / "RELEASE_NOTES.md",
                f"# Release Notes\n\n### Skipped H2\n\n{long_line}\n",
            )
            _git(repo, "add", "shared/skills/vendor-one/SKILL.md", "RELEASE_NOTES.md")
            proc, recs = self._run_step22_isolated(repo, base / "case-exempt")
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertEqual(recs, ["PASS 22 Markdown lint|staged .md files clean"])

    @unittest.skipUnless(sys.platform == "win32", "Windows-only WindowsApps Python shim test")
    def test_step22_windows_skips_windowsapps_shim_ahead_of_real_python(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            repo = base / "repo"
            repo.mkdir()
            (repo / "scripts").mkdir()
            _init_git_repo(repo)
            _write_lf(repo / "docs" / "clean.md", _clean_doc("Clean"))
            _git(repo, "add", "docs/clean.md")

            shim_dir = base / "Microsoft" / "WindowsApps"
            shim_dir.mkdir(parents=True)
            for name in ("python.cmd", "python3.cmd"):
                (shim_dir / name).write_bytes(b"@echo off\r\necho SHIM_HIJACK\r\nexit /b 99\r\n")

            proc, recs = self._run_step22_isolated(
                repo,
                base / "case-win-shim",
                prepend_path=[shim_dir],
            )
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertNotIn("SHIM_HIJACK", _combined(proc))
            self.assertEqual(recs, ["PASS 22 Markdown lint|staged .md files clean"])


class TestRepoMarkdownlintConfigAndAutoEngine(unittest.TestCase):
    """Verify repo-root .markdownlint-cli2.jsonc and --engine auto routing against it."""

    REPO_CONFIG = REPO_ROOT / ".markdownlint-cli2.jsonc"

    def _load_repo_config(self) -> dict[str, object]:
        self.assertTrue(
            self.REPO_CONFIG.is_file(),
            f"Missing repo-root config: {self.REPO_CONFIG}",
        )
        parsed = _parse_jsonc(self.REPO_CONFIG.read_text(encoding="utf-8"))
        self.assertIsInstance(parsed, dict)
        assert isinstance(parsed, dict)
        return parsed

    def test_repo_config_exists_lf_no_bom_and_parses_as_jsonc(self) -> None:
        # Confirm our JSONC stripper preserves URLs inside strings while ignoring comments.
        sample = (
            "// top comment\n"
            "{\n"
            '  "url": "https://example.com//keep/*ok*/", // trailing comment\n'
            '  "escaped": "quote \\" // still string"\n'
            "}\n"
        )
        self.assertEqual(
            _parse_jsonc(sample),
            {
                "url": "https://example.com//keep/*ok*/",
                "escaped": 'quote " // still string',
            },
        )

        self.assertTrue(
            self.REPO_CONFIG.is_file(),
            f"Missing repo-root config: {self.REPO_CONFIG}",
        )
        raw = self.REPO_CONFIG.read_bytes()
        self.assertFalse(
            raw.startswith(b"\xef\xbb\xbf"),
            ".markdownlint-cli2.jsonc must not have a UTF-8 BOM",
        )
        self.assertNotIn(
            b"\r",
            raw,
            ".markdownlint-cli2.jsonc must use LF line endings",
        )
        self.assertTrue(
            raw.endswith(b"\n") and not raw.endswith(b"\n\n"),
            ".markdownlint-cli2.jsonc must end with a single LF newline",
        )
        parsed = _parse_jsonc(raw.decode("utf-8"))
        self.assertIsInstance(parsed, dict)

    def test_repo_config_enforces_required_rules_and_md060_disabled(self) -> None:
        data = self._load_repo_config()
        cfg = data.get("config")
        self.assertIsInstance(cfg, dict)
        assert isinstance(cfg, dict)

        self.assertIs(cfg.get("default"), True)
        self.assertEqual(
            cfg.get("MD013"),
            {
                "line_length": 80,
                "tables": False,
                "code_blocks": False,
                "strict": False,
                "stern": False,
            },
        )
        self.assertEqual(cfg.get("MD024"), {"siblings_only": True})
        self.assertIs(cfg.get("MD060"), False)

    def test_repo_config_md041_override_for_claude_and_rules(self) -> None:
        data = self._load_repo_config()
        overrides = data.get("overrides")
        self.assertIsInstance(overrides, list)
        assert isinstance(overrides, list)

        matching = [
            entry
            for entry in overrides
            if isinstance(entry, dict)
            and entry.get("config") == {"MD041": False}
            and entry.get("combine") == "merge"
        ]
        self.assertTrue(
            matching,
            f"Expected MD041:false merge override in overrides, got: {overrides}",
        )
        filters: set[str] = set()
        for entry in matching:
            filt = entry.get("filter")
            if isinstance(filt, list):
                filters.update(item for item in filt if isinstance(item, str))

        for required_glob in (
            "**/CLAUDE.md",
            "shared/rules/*.md",
            ".claude/rules/*.md",
            ".cursor/rules/*.mdc",
        ):
            self.assertIn(
                required_glob,
                filters,
                f"Missing MD041 override filter glob '{required_glob}'",
            )

    def test_repo_config_ignores_required_globs_and_vendored_skills(self) -> None:
        data = self._load_repo_config()
        ignores = data.get("ignores")
        self.assertIsInstance(ignores, list)
        assert isinstance(ignores, list)

        for required_ignore in (
            "**/.git/**",
            "**/.scratch/**",
            "**/.aitools/**",
            "**/node_modules/**",
            "deploy/**",
            "harvesting/**",
            "**/._*",
            "**/.DS_Store",
        ):
            self.assertIn(
                required_ignore,
                ignores,
                f"Missing required ignore glob '{required_ignore}'",
            )

        vendored_manifest = REPO_ROOT / "scripts" / "vendored-skills.json"
        if vendored_manifest.is_file():
            manifest_data = json.loads(vendored_manifest.read_text(encoding="utf-8"))
            for src in manifest_data.get("sources", []):
                for skill_name in src.get("skills", []):
                    expected_glob = f"shared/skills/{skill_name}/**"
                    self.assertIn(
                        expected_glob,
                        ignores,
                        f"Vendored skill '{skill_name}' from scripts/vendored-skills.json "
                        f"missing ignore glob '{expected_glob}' in .markdownlint-cli2.jsonc",
                    )

    def test_engine_auto_detects_global_cli2_and_passes_repo_root_config(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            fake_bin = base / "bin"
            cap_file = base / "cli2-auto-capture.json"
            target_rel = "shared/skills/intent-writing/references/shape.md"
            target = REPO_ROOT / target_rel
            self.assertTrue(target.is_file(), f"Missing target fixture: {target}")

            env = dict(os.environ)
            env["PATH"] = f"{fake_bin}{os.pathsep}{env.get('PATH', '')}"

            # 1. Mocked global markdownlint-cli2 reports an MD013 diagnostic -> parsed and returned.
            _create_fake_cli2(
                fake_bin,
                exit_code=1,
                stdout_msg=(
                    "markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\n"
                    f"Finding: :{target_rel}\n"
                    "Linting: 1 file\n"
                    "Summary: 1 issue in 1 file"
                ),
                stderr_msg=(
                    f"{target_rel}:12:81 error MD013/line-length "
                    "Line length [Expected: 80; Actual: 92]"
                ),
                capture_file=cap_file,
            )
            proc = _run_checker(
                ["--engine", "auto", "--root", str(REPO_ROOT), str(target)],
                env=env,
            )
            self.assertEqual(proc.returncode, 1, _combined(proc))
            self.assertIn(
                f"[ERROR] {target_rel}:12 MD013: Line length [Expected: 80; Actual: 92]",
                proc.stdout,
            )
            captured = json.loads(cap_file.read_text(encoding="utf-8"))
            self.assertIn("--config", captured["argv"])
            cfg_idx = captured["argv"].index("--config")
            self.assertEqual(
                Path(captured["argv"][cfg_idx + 1]).resolve(),
                self.REPO_CONFIG.resolve(),
                "Expected --engine auto to pass repo-root .markdownlint-cli2.jsonc, not a temp file",
            )
            self.assertIn(f":{target_rel}", captured["argv"])
            self.assertIsNotNone(captured["config"])
            self.assertIs(captured["config"]["config"].get("MD060"), False)
            self.assertEqual(
                captured["config"]["config"].get("MD024"),
                {"siblings_only": True},
            )

            # 2. Mocked global markdownlint-cli2 reports clean -> exit 0 with repo-root config.
            _create_fake_cli2(
                fake_bin,
                exit_code=0,
                stdout_msg=(
                    "markdownlint-cli2 v0.24.2 (markdownlint v0.42.2)\n"
                    "Summary: 0 issues"
                ),
                capture_file=cap_file,
            )
            proc_ok = _run_checker(
                ["--engine", "auto", "--root", str(REPO_ROOT), "--check-intent", str(target)],
                env=env,
            )
            self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))
            self.assertIn("0 error(s)", proc_ok.stdout)
            captured_ok = json.loads(cap_file.read_text(encoding="utf-8"))
            cfg_idx_ok = captured_ok["argv"].index("--config")
            self.assertEqual(
                Path(captured_ok["argv"][cfg_idx_ok + 1]).resolve(),
                self.REPO_CONFIG.resolve(),
            )

    def test_engine_auto_falls_back_to_python_when_cli2_absent_from_path(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            empty_bin = base / "empty-bin"
            empty_bin.mkdir()
            env = dict(os.environ)
            env["PATH"] = str(empty_bin)

            long_line = "word " * 22 + "end."
            bad_doc = _write_lf(base / "bad.md", f"## Not H1\n\n{long_line}\n")
            proc_bad = _run_checker(
                ["--engine", "auto", "--root", str(REPO_ROOT), str(bad_doc)],
                cwd=base,
                env=env,
            )
            self.assertEqual(proc_bad.returncode, 1, _combined(proc_bad))
            self.assertIn("MD041", proc_bad.stdout)
            self.assertIn("MD013", proc_bad.stdout)
            self.assertIn("2 error(s)", proc_bad.stdout)

            clean_doc = _write_lf(base / "clean.md", _clean_doc())
            proc_ok = _run_checker(
                ["--engine", "auto", "--root", str(REPO_ROOT), "--check-intent", str(clean_doc)],
                cwd=base,
                env=env,
            )
            self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))
            self.assertIn("0 error(s)", proc_ok.stdout)


if __name__ == "__main__":
    unittest.main()
