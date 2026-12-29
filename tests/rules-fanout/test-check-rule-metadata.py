#!/usr/bin/env python3
"""test-check-rule-metadata.py -- unit and integration tests for scripts/check-rule-metadata.py.

Intent:
    Purpose: Verify all behavior of scripts/check-rule-metadata.py via strict
    RED->GREEN TDD across mutual exclusion of Always-On vs Conditional metadata,
    malformed/empty conditional metadata and duplicate delivery keys, platform-key
    leakage in shared/rules, file discovery filtering and deterministic sorted
    POSIX output, UTF-8 BOM/CRLF handling, and CLI exit codes (0, 1, 2).
    Scope: End-to-end CLI tests of scripts/check-rule-metadata.py using isolated
    temporary directories plus non-mutating smoke tests on the current worktree
    across macOS, Linux, and Windows.
    Audience: Maintainers, CI workflows across macOS/Linux/Windows, and reviewers.

Usage:
    macOS / Linux (bash):
        python3 tests/rules-fanout/test-check-rule-metadata.py -v

    Windows (PowerShell):
        python tests/rules-fanout/test-check-rule-metadata.py -v

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = REPO_ROOT / "scripts" / "check-rule-metadata.py"

FINDING_LINE_RE = re.compile(r"^[^:\n]+:\d+: [a-z0-9-]+: .+$")


def _write_lf(path: Path, text: str) -> Path:
    """Write UTF-8 LF text without platform newline translation."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.encode("utf-8"))
    return path


def _write_bytes(path: Path, data: bytes) -> Path:
    """Write exact raw bytes to path."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


def _run_checker(
    args: list[str],
    *,
    cwd: Path | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run scripts/check-rule-metadata.py as a subprocess with UTF-8 decoding."""
    if not SCRIPT_PATH.is_file():
        raise FileNotFoundError(f"Missing target script: {SCRIPT_PATH}")
    cmd = [sys.executable, str(SCRIPT_PATH), *args]
    proc = subprocess.run(
        cmd,
        cwd=str(cwd) if cwd is not None else None,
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


def _finding_lines(stdout: str) -> list[str]:
    """Extract formatted finding lines (<rel_posix_path>:<line>: <code_id>: <msg>)."""
    return [line for line in stdout.splitlines() if FINDING_LINE_RE.match(line)]


class TestCliAndEnvironment(unittest.TestCase):
    """Verify CLI flags, help output, exit codes, and error handling."""

    def test_help_flag_exits_zero_and_documents_usage(self) -> None:
        for flag in ("--help", "-h"):
            with self.subTest(flag=flag):
                proc = _run_checker([flag])
                self.assertEqual(proc.returncode, 0, msg=proc.stderr)
                self.assertIn("--root", proc.stdout)
                self.assertIn("--dirs", proc.stdout)
                self.assertIn("--quiet", proc.stdout)
                self.assertIn("python3", proc.stdout)
                self.assertIn("python ", proc.stdout)

    def test_default_root_resolves_repo_root_independent_of_cwd(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = _run_checker([], cwd=Path(tmp))
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])
            self.assertIn("0 error(s)", proc.stdout)

    def test_missing_root_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            missing_root = Path(tmp) / "does-not-exist"
            proc = _run_checker(["--root", str(missing_root)])
            self.assertEqual(proc.returncode, 2)
            self.assertTrue(proc.stderr.strip(), "expected diagnostic message on stderr")

    def test_missing_default_target_dir_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = _run_checker(["--root", tmp])
            self.assertEqual(proc.returncode, 2)
            self.assertTrue(proc.stderr.strip(), "expected diagnostic message on stderr")

    def test_missing_explicit_target_dir_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "shared" / "rules").mkdir(parents=True)
            proc = _run_checker(["--root", str(root), "--dirs", "shared/rules", "nonexistent/dir"])
            self.assertEqual(proc.returncode, 2)
            self.assertTrue(proc.stderr.strip(), "expected diagnostic message on stderr")

    def test_unreadable_invalid_utf8_file_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_bytes(root / "shared" / "rules" / "corrupt.md", b"\xff\xfe\x00\x80")
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 2)
            self.assertIn("corrupt.md", proc.stderr)

    @unittest.skipIf(
        os.name != "posix" or (hasattr(os, "geteuid") and os.geteuid() == 0),
        "POSIX non-root chmod permission test",
    )
    def test_unreadable_permission_denied_file_exits_two(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            locked = _write_lf(root / "shared" / "rules" / "locked.md", "## Locked\n")
            os.chmod(locked, 0o000)
            try:
                proc = _run_checker(["--root", str(root)])
            finally:
                os.chmod(locked, 0o600)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("locked.md", proc.stderr)

    def test_quiet_flag_suppresses_findings_but_preserves_exit_code_and_summary(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "bad.md",
                "---\nalwaysApply: true\npaths:\n  - scripts/**\n---\n\n## Bad\n",
            )
            proc = _run_checker(["--root", str(root), "--quiet"])
            self.assertEqual(proc.returncode, 1)
            self.assertEqual(_finding_lines(proc.stdout), [])
            self.assertTrue(proc.stdout.strip(), "expected summary line in --quiet mode")

    def test_worktree_like_ancestor_paths_not_ignored(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / ".scratch" / "worktrees" / "Me7bd-009.bak.test" / "repo"
            _write_lf(
                root / "shared" / "rules" / "conflict.md",
                "---\ndelivery: always-on\npaths:\n  - scripts/**\n---\n\n## Conflict\n",
            )
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 1, msg=proc.stdout)
            lines = _finding_lines(proc.stdout)
            self.assertTrue(
                any(
                    line.startswith("shared/rules/conflict.md:3: conflicting-delivery-metadata:")
                    for line in lines
                ),
                msg=f"Unexpected findings: {lines}",
            )


class TestValidFixtures(unittest.TestCase):
    """Verify valid Always-On and Conditional rule metadata passes cleanly."""

    def test_always_on_without_frontmatter_and_body_thematic_break_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "always.md",
                "## Always On Rule\n\nSome text.\n\n---\n\nMore text after thematic break.\n",
            )
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_conditional_paths_block_list_indented_and_col0_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "indented.md",
                "---\npaths:\n  # comment inside list\n  - scripts/**\n  - shared/** # inline comment\n---\n\n## Indented\n",
            )
            _write_lf(
                root / "shared" / "rules" / "col0.md",
                "---\npaths:\n- scripts/**\n- shared/**\n---\n\n## Col0\n",
            )
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_conditional_paths_inline_list_scalar_and_multiline_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "inline.md",
                '---\npaths: ["a/**", "b/{x,y}/**"] # trailing comment\n---\n\n## Inline\n',
            )
            _write_lf(
                root / "shared" / "rules" / "scalar.md",
                '---\npaths: "scripts/**" # quoted scalar\n---\n\n## Scalar\n',
            )
            _write_lf(
                root / "shared" / "rules" / "unquoted-scalar.md",
                "---\npaths: scripts/** # unquoted scalar\n---\n\n## Unquoted Scalar\n",
            )
            _write_lf(
                root / "shared" / "rules" / "multiline.md",
                '---\npaths: [\n  "scripts/**", # first\n  "shared/**", # second\n]\n---\n\n## Multiline\n',
            )
            _write_lf(
                root / "shared" / "rules" / "triple-dot.md",
                "---\npaths:\n  - scripts/**\n...\n\n## Triple Dot Close\n",
            )
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_utf8_bom_and_crlf_clean_rule_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw = b"\xef\xbb\xbf---\r\npaths:\r\n  - scripts/**\r\n---\r\n\r\n## Clean BOM CRLF\r\n"
            _write_bytes(root / "shared" / "rules" / "bom-crlf.md", raw)
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_real_worktree_shared_rules_passes(self) -> None:
        proc = _run_checker(["--root", str(REPO_ROOT)])
        self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
        self.assertEqual(_finding_lines(proc.stdout), [])
        self.assertIn("0 error(s)", proc.stdout)

    def test_real_worktree_claude_and_antigravity_rules_pass(self) -> None:
        proc = _run_checker(
            ["--root", str(REPO_ROOT), "--dirs", ".claude/rules", "shared/antigravity/rules"]
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
        self.assertEqual(_finding_lines(proc.stdout), [])
        self.assertIn("0 error(s)", proc.stdout)


class TestMutualExclusionInvariant1(unittest.TestCase):
    """Verify Invariant 1: Always-On and Conditional metadata cannot coexist."""

    def test_always_apply_true_and_paths_conflict(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "both.md",
                "---\nalwaysApply: true\npaths:\n  - scripts/**\n---\n\n## Both\n",
            )
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertTrue(
                any(
                    line.startswith("shared/rules/both.md:3: conflicting-delivery-metadata:")
                    for line in lines
                ),
                msg=f"Expected conflicting-delivery-metadata at line 3, got: {lines}",
            )

    def test_always_apply_true_and_globs_conflict_in_cursor_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / ".cursor" / "rules" / "conflict.mdc",
                '---\ndescription: Conflict\nglobs: "*.py"\nalwaysApply: true\n---\n\n## Conflict\n',
            )
            proc = _run_checker(["--root", str(root), "--dirs", ".cursor/rules"])
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertEqual(len(lines), 1, msg=f"Expected single conflict finding, got: {lines}")
            self.assertTrue(
                lines[0].startswith(".cursor/rules/conflict.mdc:4: conflicting-delivery-metadata:"),
                msg=f"Unexpected line: {lines[0]}",
            )

    def test_trigger_always_on_and_paths_conflict_in_antigravity_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "antigravity" / "rules" / "conflict.md",
                "---\ntrigger: always_on\npaths:\n  - scripts/**\n---\n\n## Conflict\n",
            )
            proc = _run_checker(["--root", str(root), "--dirs", "shared/antigravity/rules"])
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertEqual(len(lines), 1, msg=f"Expected single conflict finding, got: {lines}")
            self.assertTrue(
                lines[0].startswith(
                    "shared/antigravity/rules/conflict.md:3: conflicting-delivery-metadata:"
                ),
                msg=f"Unexpected line: {lines[0]}",
            )

    def test_all_always_on_vs_conditional_matrix_combinations_fail(self) -> None:
        cases: list[tuple[str, str, int]] = [
            ("trigger_always_on+globs", 'trigger: always_on\nglobs: "*.md"\n', 3),
            ("delivery_always_on+paths", 'delivery: always-on\npaths: ["scripts/**"]\n', 3),
            ("delivery_always_on+globs", 'delivery: always-on\nglobs: "*.py"\n', 3),
            ("alwaysApply+trigger_model_decision", "alwaysApply: true\ntrigger: model_decision\n", 3),
            ("alwaysApply+trigger_glob", "alwaysApply: true\ntrigger: glob\n", 3),
            ("trigger_always_on+delivery_conditional", "trigger: always_on\ndelivery: conditional\n", 3),
            ("paths+delivery_always_on_reversed", 'paths: ["scripts/**"]\ndelivery: always-on\n', 3),
            ("alwaysApply_true_comment+paths_comment", 'alwaysApply: true # always\npaths: ["a/**"] # cond\n', 3),
            ("alwaysApply_True_titlecase+paths", 'alwaysApply: True\npaths: ["a/**"]\n', 3),
            ("alwaysApply_quoted_true+paths", 'alwaysApply: "true"\npaths: ["a/**"]\n', 3),
        ]
        for label, fm, expected_line in cases:
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    _write_lf(root / "custom" / "rule.md", f"---\n{fm}---\n\n## Rule\n")
                    proc = _run_checker(["--root", str(root), "--dirs", "custom"])
                    self.assertEqual(proc.returncode, 1, msg=f"{label}: {proc.stdout}")
                    lines = _finding_lines(proc.stdout)
                    self.assertTrue(
                        any(
                            line.startswith(
                                f"custom/rule.md:{expected_line}: conflicting-delivery-metadata:"
                            )
                            for line in lines
                        ),
                        msg=f"{label}: unexpected findings: {lines}",
                    )

    def test_always_apply_false_with_globs_is_not_a_conflict(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / ".cursor" / "rules" / "valid.mdc",
                '---\ndescription: Valid conditional\nglobs: "*.py"\nalwaysApply: false\n---\n\n## Valid\n',
            )
            proc = _run_checker(["--root", str(root), "--dirs", ".cursor/rules"])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_utf8_bom_and_crlf_conflict_still_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw = (
                b"\xef\xbb\xbf---\r\n"
                b"alwaysApply: true\r\n"
                b'globs: "*.py"\r\n'
                b"---\r\n\r\n"
                b"## BOM CRLF Conflict\r\n"
            )
            _write_bytes(root / ".cursor" / "rules" / "bom-conflict.mdc", raw)
            proc = _run_checker(["--root", str(root), "--dirs", ".cursor/rules"])
            self.assertEqual(proc.returncode, 1, msg=proc.stdout)
            lines = _finding_lines(proc.stdout)
            self.assertTrue(
                any(
                    line.startswith(".cursor/rules/bom-conflict.mdc:3: conflicting-delivery-metadata:")
                    for line in lines
                ),
                msg=f"Unexpected findings: {lines}",
            )


class TestMalformedAndEmptyMetadataInvariant2(unittest.TestCase):
    """Verify Invariant 2: unclosed frontmatter, empty paths/globs, duplicate delivery keys."""

    def test_unclosed_frontmatter_fails_at_line_one(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "unclosed.md",
                "---\npaths:\n  - scripts/**\n\n## Never Closed\n",
            )
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertEqual(len(lines), 1, msg=f"Unexpected findings: {lines}")
            self.assertTrue(
                lines[0].startswith("shared/rules/unclosed.md:1: unclosed-frontmatter:"),
                msg=f"Unexpected line: {lines[0]}",
            )

    def test_empty_paths_variants_fail(self) -> None:
        cases: list[tuple[str, str]] = [
            ("bare_empty", "paths:\n"),
            ("empty_inline_list", "paths: []\n"),
            ("spaced_inline_list", "paths: [   ]\n"),
            ("empty_double_quoted", 'paths: ""\n'),
            ("empty_single_quoted", "paths: ''\n"),
            ("whitespace_quoted", 'paths: "   "\n'),
            ("null_scalar", "paths: null\n"),
            ("tilde_null", "paths: ~\n"),
            ("comment_only_value", "paths: # commented out\n"),
            ("comment_only_block", "paths:\n  # - scripts/**\n"),
            ("empty_block_item", 'paths:\n  - ""\n'),
            ("empty_dash_item", "paths:\n  -\n"),
            ("empty_quoted_inline_items", 'paths: ["", \'\']\n'),
            ("mixed_valid_and_empty_inline", 'paths: ["scripts/**", ""]\n'),
            ("mixed_valid_and_empty_block", 'paths:\n  - scripts/**\n  - ""\n'),
            ("unclosed_inline_list", 'paths: ["scripts/**"\n'),
        ]
        for label, fm in cases:
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    _write_lf(root / "shared" / "rules" / "empty.md", f"---\n{fm}---\n\n## Empty\n")
                    proc = _run_checker(["--root", str(root)])
                    self.assertEqual(proc.returncode, 1, msg=f"{label}: {proc.stdout}")
                    lines = _finding_lines(proc.stdout)
                    self.assertTrue(
                        any(
                            line.startswith("shared/rules/empty.md:2: empty-conditional-metadata:")
                            for line in lines
                        ),
                        msg=f"{label}: unexpected findings: {lines}",
                    )

    def test_empty_globs_variants_fail_in_cursor_dir(self) -> None:
        cases: list[tuple[str, str]] = [
            ("bare_empty", "globs:\nalwaysApply: false\n"),
            ("empty_inline_list", "globs: []\nalwaysApply: false\n"),
            ("empty_double_quoted", 'globs: ""\nalwaysApply: false\n'),
            ("empty_single_quoted", "globs: ''\nalwaysApply: false\n"),
            ("commas_only", 'globs: " , "\nalwaysApply: false\n'),
            ("null_scalar", "globs: null\nalwaysApply: false\n"),
        ]
        for label, fm in cases:
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    _write_lf(root / ".cursor" / "rules" / "empty.mdc", f"---\n{fm}---\n\n## Empty\n")
                    proc = _run_checker(["--root", str(root), "--dirs", ".cursor/rules"])
                    self.assertEqual(proc.returncode, 1, msg=f"{label}: {proc.stdout}")
                    lines = _finding_lines(proc.stdout)
                    self.assertTrue(
                        any(
                            line.startswith(".cursor/rules/empty.mdc:2: empty-conditional-metadata:")
                            for line in lines
                        ),
                        msg=f"{label}: unexpected findings: {lines}",
                    )

    def test_hash_inside_quoted_glob_not_stripped_as_comment(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / ".cursor" / "rules" / "hash.mdc",
                '---\nglobs: "#special/**" # trailing comment\nalwaysApply: false\n---\n\n## Hash\n',
            )
            proc = _run_checker(["--root", str(root), "--dirs", ".cursor/rules"])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_duplicate_delivery_keys_fail(self) -> None:
        cases: list[tuple[str, str, int]] = [
            ("dup_paths", 'paths: ["a/**"]\npaths: ["b/**"]\n', 3),
            ("dup_globs", 'globs: "*.py"\nglobs: "*.sh"\n', 3),
            ("dup_alwaysApply", "alwaysApply: false\nalwaysApply: false\n", 3),
            ("dup_alwaysApply_case", "alwaysApply: false\nalwaysapply: false\n", 3),
            ("dup_trigger", "trigger: always_on\ntrigger: always_on\n", 3),
            ("dup_delivery", "delivery: conditional\ndelivery: conditional\n", 3),
        ]
        for label, fm, expected_line in cases:
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    _write_lf(root / "custom" / "dup.md", f"---\n{fm}---\n\n## Dup\n")
                    proc = _run_checker(["--root", str(root), "--dirs", "custom"])
                    self.assertEqual(proc.returncode, 1, msg=f"{label}: {proc.stdout}")
                    lines = _finding_lines(proc.stdout)
                    self.assertTrue(
                        any(
                            line.startswith(
                                f"custom/dup.md:{expected_line}: duplicate-delivery-key:"
                            )
                            for line in lines
                        ),
                        msg=f"{label}: unexpected findings: {lines}",
                    )


class TestPlatformKeyLeakageInvariant3(unittest.TestCase):
    """Verify Invariant 3: Cursor/Antigravity keys forbidden in shared/rules, allowed in native dirs."""

    def test_shared_rules_forbids_cursor_and_antigravity_keys(self) -> None:
        cases: list[tuple[str, str]] = [
            ("alwaysApply_true", "alwaysApply: true\n"),
            ("alwaysApply_false", "alwaysApply: false\n"),
            ("globs_scalar", 'globs: "*.py"\n'),
            ("trigger_always_on", "trigger: always_on\n"),
            ("trigger_model_decision", "trigger: model_decision\n"),
        ]
        for label, fm in cases:
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    _write_lf(root / "shared" / "rules" / "leak.md", f"---\n{fm}---\n\n## Leak\n")
                    proc = _run_checker(["--root", str(root)])
                    self.assertEqual(proc.returncode, 1, msg=f"{label}: {proc.stdout}")
                    lines = _finding_lines(proc.stdout)
                    self.assertTrue(
                        any(
                            line.startswith("shared/rules/leak.md:2: platform-key-leakage:")
                            for line in lines
                        ),
                        msg=f"{label}: unexpected findings: {lines}",
                    )

    def test_cursor_and_antigravity_dirs_allow_native_keys(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / ".cursor" / "rules" / "always.mdc",
                "---\ndescription: Always on\nalwaysApply: true\n---\n\n## Always\n",
            )
            _write_lf(
                root / ".cursor" / "rules" / "cond.mdc",
                '---\ndescription: Scoped\nglobs: "*.py"\nalwaysApply: false\n---\n\n## Cond\n',
            )
            _write_lf(
                root / "shared" / "antigravity" / "rules" / "boot.md",
                "---\ntrigger: always_on\n---\n\n## Boot\n",
            )
            _write_lf(
                root / "shared" / "antigravity" / "rules" / "model.md",
                "---\ntrigger: model_decision\ndescription: On demand\n---\n\n## Model\n",
            )
            proc = _run_checker(
                ["--root", str(root), "--dirs", ".cursor/rules", "shared/antigravity/rules"]
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])

    def test_mixed_dirs_flags_leakage_only_in_shared_rules(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "leak.md",
                "---\ntrigger: always_on\n---\n\n## Leak\n",
            )
            _write_lf(
                root / "shared" / "antigravity" / "rules" / "ok.md",
                "---\ntrigger: always_on\n---\n\n## Ok\n",
            )
            _write_lf(
                root / ".cursor" / "rules" / "ok.mdc",
                "---\nalwaysApply: true\n---\n\n## Ok\n",
            )
            proc = _run_checker(
                [
                    "--root",
                    str(root),
                    "--dirs",
                    "shared/rules",
                    ".cursor/rules",
                    "shared/antigravity/rules",
                ]
            )
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertEqual(len(lines), 1, msg=f"Expected only shared/rules leakage, got: {lines}")
            self.assertTrue(lines[0].startswith("shared/rules/leak.md:2: platform-key-leakage:"))


class TestDiscoveryFilteringAndDeterministicOrderInvariant4(unittest.TestCase):
    """Verify Invariant 4: ignore .DS_Store, ._*, *.bak.*, scan *.md/*.mdc in sorted order."""

    def test_ignores_macos_metadata_backups_and_non_rule_extensions(self) -> None:
        bad_content = "---\nalwaysApply: true\npaths:\n  - scripts/**\n---\n\n## Bad\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rules_dir = root / "shared" / "rules"
            _write_lf(rules_dir / "clean.md", "## Clean\n")
            _write_lf(rules_dir / ".DS_Store", bad_content)
            _write_lf(rules_dir / "._clean.md", bad_content)
            _write_lf(rules_dir / "clean.md.bak.2026-12-29T000000Z", bad_content)
            _write_lf(rules_dir / "old.bak.md", bad_content)
            _write_lf(rules_dir / "notes.txt", bad_content)
            proc = _run_checker(["--root", str(root)])
            self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
            self.assertEqual(_finding_lines(proc.stdout), [])
            self.assertIn("1 file(s) checked", proc.stdout)

    def test_scans_md_and_mdc_in_deterministic_sorted_order(self) -> None:
        bad_fm = "---\ndelivery: always-on\npaths:\n  - scripts/**\n---\n\n## Bad\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            custom = root / "custom"
            _write_lf(custom / "z-rule.md", bad_fm)
            _write_lf(custom / "a-rule.mdc", bad_fm)
            _write_lf(custom / "m-rule.md", bad_fm)
            proc = _run_checker(["--root", str(root), "--dirs", "custom"])
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            files_in_order = [line.split(":", 1)[0] for line in lines]
            self.assertEqual(
                files_in_order,
                ["custom/a-rule.mdc", "custom/m-rule.md", "custom/z-rule.md"],
            )

    def test_deduplicates_repeated_dirs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "bad.md",
                "---\ntrigger: always_on\n---\n\n## Bad\n",
            )
            proc = _run_checker(["--root", str(root), "--dirs", "shared/rules", "shared/rules"])
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertEqual(len(lines), 1, msg=f"Expected deduplicated single finding, got: {lines}")

    def test_repeated_dirs_flag_and_backslash_normalization(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "leak.md",
                "---\ntrigger: always_on\n---\n\n## Leak\n",
            )
            _write_lf(
                root / ".cursor" / "rules" / "ok.mdc",
                "---\nalwaysApply: true\n---\n\n## Ok\n",
            )
            proc = _run_checker(
                ["--root", str(root), "--dirs", r"shared\rules", "--dirs", ".cursor/rules"]
            )
            self.assertEqual(proc.returncode, 1)
            lines = _finding_lines(proc.stdout)
            self.assertEqual(len(lines), 1, msg=f"Unexpected findings: {lines}")
            self.assertTrue(lines[0].startswith("shared/rules/leak.md:2: platform-key-leakage:"))


if __name__ == "__main__":
    unittest.main()
