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


def _create_fake_cli2(bin_dir: Path, exit_code: int, stdout_msg: str) -> Path:
    """Create a cross-platform fake markdownlint-cli2 executable on PATH."""
    bin_dir.mkdir(parents=True, exist_ok=True)
    helper_py = bin_dir / "_fake_cli2.py"
    _write_lf(
        helper_py,
        (
            "import json, sys\n"
            "marker = sys.argv[1:]\n"
            f"print({stdout_msg!r})\n"
            "print('CLI2_ARGV=' + json.dumps(marker))\n"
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
            self.assertIn("MD001 fake failure", _combined(proc_cli2))

            # --engine python ignores fake cli2 on PATH and passes clean.md!
            proc_py = _run_checker(["--root", tmp, "--engine", "python", str(clean)], env=env)
            self.assertEqual(proc_py.returncode, 0, _combined(proc_py))

            # Repo-local .markdownlint-cli2.jsonc is passed via --config when present.
            repo_cfg = _write_lf(root / ".markdownlint-cli2.jsonc", '{"config": {"default": true}}\n')
            _create_fake_cli2(fake_bin, exit_code=1, stdout_msg="CFG_CHECK")
            proc_cfg = _run_checker(["--root", tmp, "--engine", "cli2", str(clean)], env=env)
            self.assertEqual(proc_cfg.returncode, 1, _combined(proc_cfg))
            self.assertIn(str(repo_cfg.resolve()), _combined(proc_cfg))

            # cli2 exiting 2 propagates tool error exit 2.
            _create_fake_cli2(fake_bin, exit_code=2, stdout_msg="fatal config error")
            proc_err = _run_checker(["--root", tmp, "--engine", "cli2", str(clean)], env=env)
            self.assertEqual(proc_err.returncode, 2, _combined(proc_err))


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


if __name__ == "__main__":
    unittest.main()
