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

    def test_real_worktree_claude_rules_pass(self) -> None:
        proc = _run_checker(
            ["--root", str(REPO_ROOT), "--dirs", ".claude/rules"]
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
        self.assertEqual(_finding_lines(proc.stdout), [])
        self.assertIn("0 error(s)", proc.stdout)

    def test_next_line_indented_scalar_and_flow_list_values(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "indented-flow.md",
                '---\npaths:\n  ["scripts/**", "shared/**"]\n---\n\n## Indented Flow\n',
            )
            _write_lf(
                root / "shared" / "rules" / "indented-multi-flow.md",
                '---\npaths:\n  [\n    "scripts/**", # first\n    "shared/**", # second\n  ]\n---\n\n## Multi\n',
            )
            _write_lf(
                root / "shared" / "rules" / "indented-scalar.md",
                '---\npaths:\n  "scripts/**"\n---\n\n## Indented Scalar\n',
            )
            proc_ok = _run_checker(["--root", str(root)])
            self.assertEqual(proc_ok.returncode, 0, msg=proc_ok.stdout + proc_ok.stderr)
            self.assertEqual(_finding_lines(proc_ok.stdout), [])

        # Next-line indented scalar Always-On + next-line indented flow list Conditional MUST conflict.
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "custom" / "conflict1.md",
                '---\ntrigger:\n  always_on\npaths:\n  ["scripts/**"]\n---\n\n## Conflict 1\n',
            )
            _write_lf(
                root / "custom" / "conflict2.md",
                '---\nalwaysApply:\n  true\nglobs:\n  "*.py"\n---\n\n## Conflict 2\n',
            )
            proc_conf = _run_checker(["--root", str(root), "--dirs", "custom"])
            self.assertEqual(proc_conf.returncode, 1, msg=proc_conf.stdout)
            lines = _finding_lines(proc_conf.stdout)
            self.assertEqual(len(lines), 2, msg=f"Expected 2 conflict findings, got: {lines}")
            self.assertTrue(
                all("conflicting-delivery-metadata:" in ln for ln in lines),
                msg=f"Unexpected findings: {lines}",
            )

        # Next-line indented empty/null/malformed conditional values MUST still fail as empty.
        for label, fm in (
            ("indented_empty_flow", "paths:\n  []\n"),
            ("indented_empty_quoted", 'paths:\n  ""\n'),
            ("indented_null", "paths:\n  null\n"),
            ("indented_malformed_flow", 'paths:\n  ["scripts/**"\n'),
        ):
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    _write_lf(root / "shared" / "rules" / "empty.md", f"---\n{fm}---\n\n## Empty\n")
                    proc_emp = _run_checker(["--root", str(root)])
                    self.assertEqual(proc_emp.returncode, 1, msg=f"{label}: {proc_emp.stdout}")
                    lines = _finding_lines(proc_emp.stdout)
                    self.assertTrue(
                        any("empty-conditional-metadata:" in ln for ln in lines),
                        msg=f"{label}: unexpected findings: {lines}",
                    )

    def test_indented_scalar_with_colon_no_space_not_misclassified_as_nested_mapping(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_lf(
                root / "shared" / "rules" / "colon-scalar.md",
                "---\npaths:\n  C:/scripts/**\n---\n\n## Colon Scalar\n",
            )
            proc_ok = _run_checker(["--root", str(root)])
            self.assertEqual(proc_ok.returncode, 0, msg=proc_ok.stdout + proc_ok.stderr)
            self.assertEqual(_finding_lines(proc_ok.stdout), [])

            _write_lf(
                root / "shared" / "rules" / "nested-map.md",
                "---\npaths:\n  owner: team\n---\n\n## Nested Map\n",
            )
            proc_bad = _run_checker(["--root", str(root)])
            self.assertEqual(proc_bad.returncode, 1, msg=proc_bad.stdout)
            lines = _finding_lines(proc_bad.stdout)
            self.assertEqual(len(lines), 1, msg=f"Unexpected findings: {lines}")
            self.assertIn("nested-map.md:2: empty-conditional-metadata:", lines[0])

    @unittest.skipIf(os.name != "posix", "POSIX executable bit check")
    def test_script_has_executable_bit(self) -> None:
        self.assertTrue(
            bool(SCRIPT_PATH.stat().st_mode & stat.S_IXUSR),
            f"{SCRIPT_PATH} must be executable (100755)",
        )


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

    def test_parent_dirs_shared_and_dot_enforce_leakage_on_shared_rules_per_file(self) -> None:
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
            for dir_arg in ("shared", "."):
                with self.subTest(dir_arg=dir_arg):
                    proc = _run_checker(["--root", str(root), "--dirs", dir_arg])
                    self.assertEqual(proc.returncode, 1, msg=f"--dirs {dir_arg}: {proc.stdout}")
                    lines = _finding_lines(proc.stdout)
                    self.assertEqual(
                        len(lines),
                        1,
                        msg=f"--dirs {dir_arg}: expected only shared/rules leakage, got: {lines}",
                    )
                    self.assertTrue(
                        lines[0].startswith("shared/rules/leak.md:2: platform-key-leakage:"),
                        msg=f"--dirs {dir_arg}: unexpected line: {lines[0]}",
                    )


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


def _find_git_bash_on_windows() -> str | None:
    """Locate Git Bash (never WSL System32 bash.exe) on Windows."""
    candidates: list[Path] = []
    git_exe = shutil.which("git")
    if git_exe:
        git_path = Path(git_exe).resolve()
        for parent in (git_path.parent.parent, git_path.parent):
            candidates.append(parent / "bin" / "bash.exe")
            candidates.append(parent / "usr" / "bin" / "bash.exe")
    candidates.extend(
        [
            Path(r"C:\Program Files\Git\bin\bash.exe"),
            Path(r"C:\Program Files\Git\usr\bin\bash.exe"),
            Path(r"C:\Program Files (x86)\Git\bin\bash.exe"),
        ]
    )
    for cand in candidates:
        if cand.is_file():
            return str(cand)
    return None


class TestPrePushStep11Wiring(unittest.TestCase):
    """Static parity and live isolated execution tests for check-pre-push.{sh,ps1} Step 11."""

    SH_SCRIPT = REPO_ROOT / "scripts" / "check-pre-push.sh"
    PS1_SCRIPT = REPO_ROOT / "scripts" / "check-pre-push.ps1"

    def test_static_parity_step_range_shim_filter_and_bom_crlf(self) -> None:
        sh_text = self.SH_SCRIPT.read_text(encoding="utf-8")
        ps1_bytes = self.PS1_SCRIPT.read_bytes()
        ps1_text = ps1_bytes.decode("utf-8")

        # .ps1 raw-byte hygiene: zero UTF-8 BOM and strict CRLF endings.
        self.assertFalse(
            ps1_bytes.startswith(b"\xef\xbb\xbf"),
            "scripts/check-pre-push.ps1 must not have a UTF-8 BOM",
        )
        self.assertIn(b"\r\n", ps1_bytes, "scripts/check-pre-push.ps1 must use CRLF line endings")
        self.assertIsNone(
            re.search(rb"(?<!\r)\n", ps1_bytes),
            "scripts/check-pre-push.ps1 contains bare LF line endings",
        )

        # Zero-commits skip range covers at least 1-11 (updated to 1-12) in both twins.
        self.assertIn('step_skip "1-12"', sh_text)
        self.assertIn('StepSkip "1-12"', ps1_text)
        sh_range_m = re.search(r'step_skip "1-(\d+)"', sh_text)
        ps1_range_m = re.search(r'StepSkip "1-(\d+)"', ps1_text)
        self.assertIsNotNone(sh_range_m)
        self.assertIsNotNone(ps1_range_m)
        assert sh_range_m is not None and ps1_range_m is not None
        self.assertGreaterEqual(int(sh_range_m.group(1)), 11)
        self.assertEqual(sh_range_m.group(1), ps1_range_m.group(1))

        sh_sec11 = _extract_lines_between(sh_text, r"^# 11\. ", r"^# (?:12\. |Summary \+ exit)")
        ps1_sec11 = _extract_lines_between(ps1_text, r"^# 11\. ", r"^# (?:12\. |Summary \+ exit)")
        self.assertIsNotNone(sh_sec11, "Step 11 missing in scripts/check-pre-push.sh")
        self.assertIsNotNone(ps1_sec11, "Step 11 missing in scripts/check-pre-push.ps1")
        assert ps1_sec11 is not None

        self.assertIn(
            "-All",
            ps1_sec11,
            "Step 11 in check-pre-push.ps1 must pass -All to Get-Command",
        )
        self.assertIn(
            "-CommandType Application",
            ps1_sec11,
            "Step 11 in check-pre-push.ps1 must pass -CommandType Application",
        )
        self.assertIn(
            "WindowsApps|System32|Sysnative",
            ps1_sec11,
            "Step 11 in check-pre-push.ps1 must skip WindowsApps|System32|Sysnative shims",
        )

    def _run_step11_isolated(
        self,
        repo: Path,
        work_tmp: Path,
        *,
        prepend_path: list[Path] | None = None,
    ) -> tuple[subprocess.CompletedProcess[str], list[str]]:
        (repo / "scripts").mkdir(parents=True, exist_ok=True)
        shutil.copy2(SCRIPT_PATH, repo / "scripts" / "check-rule-metadata.py")
        iso_home = work_tmp / "iso-home"
        iso_home.mkdir(parents=True, exist_ok=True)
        rec_file = work_tmp / "step11.rec"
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
            sec11 = _extract_lines_between(sh_text, r"^# 11\. ", r"^# (?:12\. |Summary \+ exit)")
            self.assertIsNotNone(sec11)
            assert sec11 is not None
            sec_file = work_tmp / "step11-sec.sh"
            _write_lf(sec_file, sec11)
            runner = work_tmp / "run-step11.sh"
            _write_lf(
                runner,
                (
                    "set -euo pipefail\n"
                    'step_pass() { printf "PASS %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_fail() { printf "FAIL %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_warn() { printf "WARN %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_skip() { printf "SKIP %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'REPO_ROOT="$STEP_REPO"\n'
                    'cd "$REPO_ROOT"\n'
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
            self.assertIsNotNone(pwsh_exe, "pwsh is required on Windows to test check-pre-push.ps1")
            assert pwsh_exe is not None
            ps1_text = self.PS1_SCRIPT.read_text(encoding="utf-8")
            sec11 = _extract_lines_between(ps1_text, r"^# 11\. ", r"^# (?:12\. |Summary \+ exit)")
            self.assertIsNotNone(sec11)
            assert sec11 is not None
            runner = work_tmp / "run-step11.ps1"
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
                    f"{sec11}\n"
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

    def test_step11_live_pass_and_conflict_fail(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            repo = base / "repo"
            _write_lf(repo / "shared" / "rules" / "clean.md", "## Always On\n\nClean rule.\n")
            proc_ok, recs_ok = self._run_step11_isolated(repo, base / "case-pass")
            self.assertEqual(proc_ok.returncode, 0, proc_ok.stdout + proc_ok.stderr)
            self.assertEqual(
                recs_ok,
                ["PASS 11 Rule delivery metadata|shared/rules delivery metadata clean"],
            )

            _write_lf(
                repo / "shared" / "rules" / "conflict.md",
                "---\nalwaysApply: true\npaths:\n  - scripts/**\n---\n\n## Conflict\n",
            )
            proc_bad, recs_bad = self._run_step11_isolated(repo, base / "case-fail")
            self.assertEqual(proc_bad.returncode, 0, proc_bad.stdout + proc_bad.stderr)
            self.assertEqual(len(recs_bad), 1, recs_bad)
            self.assertTrue(recs_bad[0].startswith("FAIL 11 Rule delivery metadata|"), recs_bad)
            self.assertIn("conflicting-delivery-metadata", proc_bad.stdout + proc_bad.stderr)

    @unittest.skipUnless(sys.platform == "win32", "Windows-only WindowsApps Python shim test")
    def test_step11_windows_skips_windowsapps_shim_ahead_of_real_python(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            repo = base / "repo"
            _write_lf(repo / "shared" / "rules" / "clean.md", "## Always On\n\nClean rule.\n")
            shim_dir = base / "Microsoft" / "WindowsApps"
            shim_dir.mkdir(parents=True)
            for name in ("python.cmd", "python3.cmd"):
                (shim_dir / name).write_bytes(b"@echo off\r\necho SHIM_HIJACK\r\nexit /b 99\r\n")

            proc, recs = self._run_step11_isolated(
                repo,
                base / "case-win-shim",
                prepend_path=[shim_dir],
            )
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            self.assertNotIn("SHIM_HIJACK", proc.stdout + proc.stderr)
            self.assertEqual(
                recs,
                ["PASS 11 Rule delivery metadata|shared/rules delivery metadata clean"],
            )


class TestBuildDeployPreflightWiring(unittest.TestCase):
    """Static CR-strip check and live isolated preflight abort test for scripts/build-deploy.sh."""

    BUILD_DEPLOY = REPO_ROOT / "scripts" / "build-deploy.sh"
    AITOOLS_LIB = REPO_ROOT / "scripts" / "aitools-lib.sh"

    def test_static_preflight_strips_cr_before_logging(self) -> None:
        text = self.BUILD_DEPLOY.read_text(encoding="utf-8")
        section = _extract_lines_between(
            text,
            r"^# Rule delivery metadata preflight:",
            r"^# \(Hook contents",
        )
        self.assertIsNotNone(section, "Rule delivery metadata preflight block missing in build-deploy.sh")
        assert section is not None
        self.assertIn(
            "tr -d '\\r'",
            section,
            "build-deploy.sh rule-metadata preflight must strip \\r from _rm_out before logging",
        )

    def test_live_build_deploy_aborts_before_backup_on_conflicting_shared_rule(self) -> None:
        node_exe = shutil.which("node")
        if node_exe is None:
            self.skipTest("node not on PATH; build-deploy.sh skips preflight without node")

        bash_exe = _find_git_bash_on_windows() if sys.platform == "win32" else (shutil.which("bash") or "/bin/bash")
        if bash_exe is None:
            self.skipTest("Git Bash not found on Windows")

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            syn_repo = base / "syn-repo"
            dotprofile = base / "dotprofile"
            iso_home = base / "iso-home"
            (iso_home / ".aitools" / "logs").mkdir(parents=True)

            # Minimal synthetic repo with real build-deploy.sh, aitools-lib.sh, check-rule-metadata.py.
            (syn_repo / "scripts").mkdir(parents=True)
            shutil.copy2(self.BUILD_DEPLOY, syn_repo / "scripts" / "build-deploy.sh")
            shutil.copy2(self.AITOOLS_LIB, syn_repo / "scripts" / "aitools-lib.sh")
            shutil.copy2(SCRIPT_PATH, syn_repo / "scripts" / "check-rule-metadata.py")
            _write_lf(syn_repo / "scripts" / "register-hooks.py", "#!/usr/bin/env python3\n")
            _write_lf(syn_repo / "shared" / "claude-shared.md", "# Shared\n")
            _write_lf(syn_repo / "shared" / "skills" / "demo" / "SKILL.md", "---\nname: demo\n---\n")
            _write_lf(syn_repo / "shared" / "hooks" / "dispatch.py", "#!/usr/bin/env python3\n")
            _write_lf(syn_repo / "shared" / "hooks" / "ait_hooks" / "demo.py", "# demo\n")
            _write_lf(
                syn_repo / "shared" / "hooks" / "hooks-manifest.json",
                json.dumps(
                    {
                        "meta": {"schemaVersion": "2.0"},
                        "hooks": [{"id": "demo", "module": "ait_hooks.demo"}],
                    }
                )
                + "\n",
            )
            # Conflicting shared rule MUST abort preflight before touching dotprofile/deploy/.
            _write_lf(
                syn_repo / "shared" / "rules" / "bad.md",
                "---\nalwaysApply: true\npaths:\n  - scripts/**\n---\n\n## Bad\n",
            )

            sentinel = _write_lf(dotprofile / "deploy" / "sentinel.txt", "original-sentinel\n")

            env = dict(os.environ)
            for key in ("AITOOLS_PROFILE_FILE", "AITOOLS_MACHINE_ALIAS", "AITOOLS_SUMMARY_FILE"):
                env.pop(key, None)
            env["HOME"] = iso_home.as_posix()
            env["USERPROFILE"] = str(iso_home)
            env["AITOOLS_USER_REPO_PATH"] = dotprofile.as_posix()
            env["AITOOLS_LOG_DIR"] = (iso_home / ".aitools" / "logs").as_posix()
            env["PATH"] = os.pathsep.join(
                [str(Path(sys.executable).parent), env.get("PATH", "")]
            )

            proc = subprocess.run(
                [bash_exe, str(syn_repo / "scripts" / "build-deploy.sh")],
                env=env,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                timeout=30,
                check=False,
            )
            out = (
                proc.stdout.decode("utf-8", errors="replace")
                + "\n"
                + proc.stderr.decode("utf-8", errors="replace")
            )
            self.assertEqual(proc.returncode, 1, msg=f"Expected exit 1, got {proc.returncode}:\n{out}")
            self.assertIn("rule delivery metadata preflight failed", out)
            self.assertIn("check-rule-metadata:", out)
            deploy_log = iso_home / ".aitools" / "logs" / "deploy.log"
            self.assertTrue(deploy_log.is_file(), "expected deploy.log with preflight detail")
            log_text = deploy_log.read_text(encoding="utf-8", errors="replace")
            self.assertIn("shared/rules/bad.md", log_text)
            self.assertIn("conflicting-delivery-metadata", log_text)
            self.assertTrue(sentinel.is_file(), "sentinel.txt must remain intact")
            self.assertEqual(sentinel.read_bytes(), b"original-sentinel\n")
            bak_dirs = list(dotprofile.glob("deploy.bak.*"))
            self.assertEqual(bak_dirs, [], f"Expected 0 deploy.bak.* dirs, found: {bak_dirs}")


if __name__ == "__main__":
    unittest.main()
