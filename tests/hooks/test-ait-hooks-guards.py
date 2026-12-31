#!/usr/bin/env python3
"""test-ait-hooks-guards.py -- unit & E2E tests for Task 8 universal guard hooks.

Purpose: Verify Task 8 of plans/harness-agnostic-hooks/implementation-plan.md
(v1.2) with 100% strangler-fig parity and cross-platform Windows/POSIX safety:
- standing_order_guard.py: all 15 checks (9 universal + 6 capability-gated
  dedicated file-op checks), POSIX quote-aware scanner, subshell-wrapper
  denylist, exemptions (pwsh/powershell/perl semicolons, Incident #82
  single-line read-only sed -n, pipelines, allowlist, Incident #51 grep/find
  on Antigravity), command-only scanning (Review Focus #4 metadata subshell
  immunity), per-check and hook-level observe/enforce modes, harness-aware
  tool display names, telemetry, and cross-harness dispatch.py wire contracts
  (Claude Code, Antigravity, Cursor, Codex) including pending-context queueing
  in observe mode.
- glossary_skill_guard.py: Claude Read/Grep, Grok read_file/grep, Antigravity
  read_file, and Cursor Read matching governed registries/glossary.json only
  (including symlinks via path_walk.py), ignoring .claude/rules/glossary.md and
  other glossary.md / non-registry glossary.json files, observe context +
  hook_warn telemetry (src: "gsg"), and silent allow on other paths, loops, or
  transcript_path.
- sh_file_fixup.py: pure-Python CRLF -> LF stripping, POSIX chmod +x (guarded
  with os.name != "nt"), git ls-files -s + git update-index --chmod=+x, Windows
  backslash paths and spaces (Review Focus #4), relative tool_input.path
  resolution against event.cwd, idempotency, non-.sh/missing no-ops, index.lock
  failure with safe shell quoting, and corrupt git index handling.

Isolation: All tests run inside temporary directories with isolated HOME and
project roots. Nothing touches the real HOME or repository .scratch/.

Usage: python3 tests/hooks/test-ait-hooks-guards.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import contextlib
import dataclasses
import io
import json
import os
import shlex
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

import dispatch
from ait_hooks.hooks import (
    blocked_subagent_guard,
    delegation_duty_guard,
    glossary_skill_guard,
    partial_read_guard,
    sh_file_fixup,
    standing_order_guard,
)
from ait_hooks.ir import CanonicalEvent
from ait_hooks.lib.delegation_scorer import (
    ALL_ELEMENTS,
    DUTY_TOTAL,
    ELEMENT_GUIDANCE,
    DelegationScore,
    has_unnegated_foreign_cursor_agents,
    score_delegation_prompt,
)
from ait_hooks.runtime import RuntimeContext, build_runtime_context


def _make_git_repo(repo_dir: Path) -> None:
    """Initialize a minimal git repo with autocrlf disabled and local identity."""
    repo_dir.mkdir(parents=True, exist_ok=True)
    for args in (
        ["git", "init", "-q"],
        ["git", "config", "user.email", "test@example.com"],
        ["git", "config", "user.name", "Test User"],
        ["git", "config", "core.autocrlf", "false"],
    ):
        proc = subprocess.run(args, cwd=str(repo_dir), capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise RuntimeError(f"{args} failed: {proc.stderr}")


def _git_index_mode(repo_dir: Path, rel_path: str) -> str:
    """Return the 6-digit git index mode for rel_path inside repo_dir."""
    proc = subprocess.run(
        ["git", "ls-files", "-s", "--", rel_path],
        cwd=str(repo_dir),
        capture_output=True,
        text=True,
        check=True,
    )
    out = proc.stdout.strip()
    return out[:6] if len(out) >= 6 else ""


def _write_manifest(
    hooks_root: Path,
    hooks: list[dict[str, Any]],
    *,
    capabilities: dict[str, dict[str, str]] | None = None,
) -> None:
    hooks_root.mkdir(parents=True, exist_ok=True)
    manifest: dict[str, Any] = {"schemaVersion": "2.0", "hooks": hooks}
    if capabilities is not None:
        manifest["capabilities"] = capabilities
    (hooks_root / "hooks-manifest.json").write_text(
        json.dumps(manifest, indent=2),
        encoding="utf-8",
    )


def _run_dispatch(
    *,
    harness: str,
    native_event: str,
    payload: dict[str, Any],
    hooks_root: Path,
    home_dir: Path,
    group: str | None = None,
    hook_id: str | None = None,
    extra_env: dict[str, str] | None = None,
) -> tuple[int, str, str]:
    argv = [
        "--harness",
        harness,
        "--event",
        native_event,
        "--hooks-root",
        str(hooks_root),
    ]
    if group is not None:
        argv.extend(["--group", group])
    if hook_id is not None:
        argv.extend(["--hook", hook_id])

    env: dict[str, str] = {
        "HOME": str(home_dir),
        "USERPROFILE": str(home_dir),
        "PATH": os.environ.get("PATH", ""),
    }
    if extra_env:
        env.update(extra_env)

    stdin_bytes = io.BytesIO(json.dumps(payload).encode("utf-8"))
    stdout_buf = io.StringIO()
    stderr_buf = io.StringIO()
    rc = dispatch.main(argv, stdin=stdin_bytes, stdout=stdout_buf, stderr=stderr_buf, env=env)
    return rc, stdout_buf.getvalue(), stderr_buf.getvalue()


class StandingOrderGuardUnitTests(unittest.TestCase):
    """Unit tests covering all 15 standing_order_guard checks, exemptions, and modes."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.nogit = self.tmp_path / "nogit"
        self.nogit.mkdir()
        self.ctx = build_runtime_context(
            "claude-code",
            hooks_root=HOOKS_DIR,
            cwd=self.nogit,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _shell_event(
        self,
        command: str,
        *,
        harness: str = "claude-code",
        raw: dict[str, Any] | None = None,
    ) -> CanonicalEvent:
        return CanonicalEvent(
            harness=harness,
            event="pre_tool_use",
            session_id="sess-sog-1",
            cwd=str(self.nogit),
            capability="shell",
            native_tool="Bash" if harness == "claude-code" else "run_command",
            command=command,
            raw=raw or {},
        )

    def test_all_13_checks_block_in_enforce_mode(self) -> None:
        cases: list[tuple[str, str, str]] = [
            ("scratch", "line1\nline2\nline3\nline4", "4 lines long"),
            ("and", "git status && git log", "&&"),
            ("or", "git status || echo fail", "||"),
            ("semicolon", "echo a; echo b", "';'"),
            ("subshell", 'git commit -m "$(cat msg.txt)"', "$(...)"),
            ("backtick", "echo `date`", "backtick"),
            ("glob-rm", "rm *.tmp", "glob patterns"),
            ("glob-rm", "rm file?.log", "glob patterns"),
            ("cat", "cat README.md", "'cat'"),
            ("head", "head -n 20 README.md", "'head'"),
            ("tail", "tail -n 20 README.md", "'tail'"),
            ("sed", "sed -i 's/a/b/' file.txt", "'sed'"),
            ("awk", "awk '{print $1}' file.txt", "'awk'"),
            ("echo-redirect", "echo hello > out.txt", "echo/printf redirection"),
            ("echo-redirect", "printf 'hi\\n' > out.txt", "echo/printf redirection"),
        ]
        for expected_check, command, expected_substr in cases:
            with self.subTest(check=expected_check, command=command):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(command),
                    self.ctx,
                    {"mode": "enforce"},
                )
                self.assertEqual(verdict.action, "deny")
                self.assertEqual(verdict.mode, "enforce")
                self.assertEqual(verdict.hook_id, "standing-order-guard")
                self.assertIn(expected_substr, verdict.reason)
                self.assertEqual(verdict.metadata.get("check"), expected_check)
                self.assertEqual(
                    verdict.telemetry,
                    [{"type": "hook_block", "src": "sog", "d": {"check": expected_check}}],
                )
                self.assertEqual(verdict.log_lines, [])

    def test_three_line_command_allowed_four_line_blocked(self) -> None:
        v3 = standing_order_guard.evaluate(
            self._shell_event("echo a\necho b\necho c"),
            self.ctx,
            {},
        )
        self.assertEqual(v3.action, "allow")

        v4 = standing_order_guard.evaluate(
            self._shell_event("echo a\necho b\necho c\necho d"),
            self.ctx,
            {},
        )
        self.assertEqual(v4.action, "deny")
        self.assertEqual(v4.metadata.get("check"), "scratch")

    def test_semicolon_exemptions_and_near_misses(self) -> None:
        allowed_cmds = [
            "pwsh -NoProfile -Command '$a = 1; $b = 2'",
            "powershell -Command 'Write-Output 1; Write-Output 2'",
            "perl -e 'my $x = 1; print $x;'",
            "perl -ne 'next if /^#/; print;'",
        ]
        for cmd in allowed_cmds:
            with self.subTest(allowed=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, {})
                self.assertEqual(verdict.action, "allow")

        blocked_cmds = [
            "pwsh; echo hi",
            "perl; ls",
            "echo start; perl -e 'print 1'",
            "pwsh -Command 'a; b' && echo done",
        ]
        for cmd in blocked_cmds:
            with self.subTest(blocked=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, {})
                self.assertEqual(verdict.action, "deny")

    def test_sed_readonly_exemption_and_near_misses_incident_82(self) -> None:
        allowed_cmds = [
            "sed -n '60,75p' file.txt",
            "sed -n 1,5p scripts/aitools",
            "sed -n '$p' file.txt",
            "sed -n '10,$p' a.txt b.txt",
            "sed -n '1p' file.txt",
            "sed 's/a/b/' file.txt | head -n 5",
        ]
        for cmd in allowed_cmds:
            with self.subTest(allowed=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, {})
                self.assertEqual(verdict.action, "allow")

        near_misses = [
            "sed -i s/a/b/ file.txt",
            "sed 's/a/b/w out' file.txt",
            "sed s/a/b/ file.txt > out",
            "sed -n 1p -i file.txt",
            "sed -n '1,5w out' file.txt",
            "sed -n 1p file.txt > out",
            "sed -n 1p file.txt\nsed -i s/a/b/ file.txt",
            "sed -n '1p'",
        ]
        for cmd in near_misses:
            with self.subTest(blocked=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, {})
                self.assertEqual(verdict.action, "deny")
                self.assertEqual(verdict.metadata.get("check"), "sed")

    def test_pipeline_exemptions_and_allowlist(self) -> None:
        allowed_cmds = [
            "git status",
            "python3 -c 'print(1)'",
            "pip3 list",
            "uv run pytest",
            "npm test",
            "node -v",
            "cargo test",
            "rustup show",
            "brew list",
            "winget list",
            "choco list",
            "rm specific-file.txt",
            "cat README.md | grep aitools",
            "head -n 10 README.md | wc -l",
            "tail -n 10 README.md | sort",
            "awk '{print $1}' data.txt | sort",
            "echo hello",
            "ls -la",
        ]
        for cmd in allowed_cmds:
            with self.subTest(allowed=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, {})
                self.assertEqual(verdict.action, "allow")

        # Non-allowlisted clean command emits hook_fire allow telemetry
        ls_verdict = standing_order_guard.evaluate(self._shell_event("ls"), self.ctx, {})
        self.assertEqual(ls_verdict.action, "allow")
        self.assertEqual(
            ls_verdict.telemetry,
            [{"type": "hook_fire", "src": "sog", "d": {"result": "allow"}}],
        )

    def test_empty_or_non_shell_event_is_clean_allow(self) -> None:
        empty_ev = self._shell_event("")
        v_empty = standing_order_guard.evaluate(empty_ev, self.ctx, {})
        self.assertEqual(v_empty.action, "allow")
        self.assertEqual(v_empty.telemetry, [])

        read_ev = CanonicalEvent(
            harness="claude-code",
            event="pre_tool_use",
            capability="file_read",
            native_tool="Read",
            file_path="/tmp/foo.txt",
        )
        v_read = standing_order_guard.evaluate(read_ev, self.ctx, {})
        self.assertEqual(v_read.action, "allow")
        self.assertEqual(v_read.telemetry, [])

    def test_per_check_mode_override_and_observe_telemetry(self) -> None:
        ev_and = self._shell_event("git status && git log")
        ev_or = self._shell_event("git status || git log")
        cfg = {"mode": "enforce", "check_modes": {"and": "observe"}}

        v_and = standing_order_guard.evaluate(ev_and, self.ctx, cfg)
        self.assertEqual(v_and.action, "deny")
        self.assertEqual(v_and.mode, "observe")
        self.assertIn("[WOULD-BLOCK]", v_and.context)
        self.assertTrue(any("[WOULD-BLOCK]" in line and "git status && git log" in line for line in v_and.log_lines))
        self.assertEqual(
            v_and.telemetry,
            [{"type": "hook_warn", "src": "sog", "d": {"check": "and", "mode": "observe"}}],
        )

        # Unoverridden sibling check remains enforce
        v_or = standing_order_guard.evaluate(ev_or, self.ctx, cfg)
        self.assertEqual(v_or.action, "deny")
        self.assertEqual(v_or.mode, "enforce")
        self.assertEqual(v_or.log_lines, [])

        # Hook-level observe overrides per-check enforce (HAK-11 safety)
        v_obs = standing_order_guard.evaluate(
            ev_or,
            self.ctx,
            {"mode": "observe", "check_modes": {"or": "enforce"}},
        )
        self.assertEqual(v_obs.action, "deny")
        self.assertEqual(v_obs.mode, "observe")

    def test_harness_aware_tool_display_names(self) -> None:
        v_cc = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="claude-code"),
            self.ctx,
            {},
        )
        self.assertIn("Read tool", v_cc.reason)
        self.assertNotIn("read_file", v_cc.reason)

        v_agy = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="antigravity"),
            self.ctx,
            {},
        )
        self.assertIn("read_file tool", v_agy.reason)
        self.assertNotIn("Read tool", v_agy.reason)

        v_agy_and = standing_order_guard.evaluate(
            self._shell_event("git status && git log", harness="antigravity"),
            self.ctx,
            {},
        )
        self.assertIn("run_command tool calls", v_agy_and.reason)

        v_cursor = standing_order_guard.evaluate(
            self._shell_event("git status && git log", harness="cursor"),
            self.ctx,
            {},
        )
        self.assertIn("Shell tool calls", v_cursor.reason)

        # Unregistered harness uses clean fallback without raising KeyError
        v_unknown = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="unknown-future-harness"),
            self.ctx,
            {},
        )
        self.assertEqual(v_unknown.action, "deny")
        self.assertIn("file-read tool", v_unknown.reason)

    def test_check_groups_are_disjoint_and_complete(self) -> None:
        universal = set(standing_order_guard.UNIVERSAL_CHECKS)
        file_ops = set(standing_order_guard.DEDICATED_FILE_OP_CHECKS)
        self.assertEqual(universal & file_ops, set())
        self.assertEqual(universal | file_ops, set(standing_order_guard.DEFAULT_CHECK_MODES.keys()))
        self.assertEqual(standing_order_guard.DEFAULT_CHECK_MODES["package-runner"], "observe")
        self.assertEqual(standing_order_guard.DEFAULT_CHECK_MODES["heredoc"], "observe")
        self.assertIn("package-runner", universal)
        self.assertIn("heredoc", universal)
        self.assertEqual(len(universal), 9)
        self.assertEqual(file_ops, {"cat", "head", "tail", "sed", "awk", "echo-redirect"})

    def test_capability_gating_skips_file_ops_on_codex_enforces_on_dedicated_harnesses(self) -> None:
        file_op_cmds = [
            ("cat", "cat README.md"),
            ("head", "head -n 20 README.md"),
            ("tail", "tail -n 20 README.md"),
            ("sed", "sed -i 's/a/b/' file.txt"),
            ("awk", "awk '{print $1}' file.txt"),
            ("echo-redirect", "echo hello > out.txt"),
            ("echo-redirect", "printf 'hi\\n' > out.txt"),
        ]
        # Codex lacks dedicated file_read/Write tools -> skip all 6 dedicated file-op checks
        for expected_check, cmd in file_op_cmds:
            with self.subTest(harness="codex", check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="codex"),
                    self.ctx,
                    {"mode": "enforce"},
                )
                self.assertEqual(verdict.action, "allow")
                self.assertTrue(verdict.metadata.get("file_op_checks_skipped"))

        # Codex STILL enforces universal shell discipline + package-runner
        universal_cmds = [
            ("scratch", "a\nb\nc\nd"),
            ("and", "git status && git log"),
            ("or", "git status || echo fail"),
            ("semicolon", "echo a; echo b"),
            ("subshell", 'git commit -m "$(cat msg.txt)"'),
            ("backtick", "echo `date`"),
            ("glob-rm", "rm *.tmp"),
            ("and", "sh -c 'git status && git log'"),
            ("package-runner", "npx foo"),
        ]
        for expected_check, cmd in universal_cmds:
            with self.subTest(harness="codex-universal", check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="codex"),
                    self.ctx,
                    {"mode": "enforce", "check_modes": {"package-runner": "enforce"}},
                )
                self.assertEqual(verdict.action, "deny")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

        # Harnesses with dedicated read/write tools enforce all 6 file-op checks
        for harness in ("claude-code", "cursor", "antigravity", "grok-tui", "gemini-cli", "opencode"):
            for expected_check, cmd in file_op_cmds:
                with self.subTest(harness=harness, check=expected_check, cmd=cmd):
                    verdict = standing_order_guard.evaluate(
                        self._shell_event(cmd, harness=harness),
                        self.ctx,
                        {"mode": "enforce"},
                    )
                    self.assertEqual(verdict.action, "deny")
                    self.assertEqual(verdict.metadata.get("check"), expected_check)

        # Dynamic manifest capability overrides: empty file_read disables; populated enables
        v_custom_skip = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="custom-shell-only"),
            self.ctx,
            {
                "mode": "enforce",
                "harness_capabilities": {
                    "file_read": {"custom-shell-only": ""},
                    "file_write": {"custom-shell-only": "apply_patch"},
                },
            },
        )
        self.assertEqual(v_custom_skip.action, "allow")
        self.assertTrue(v_custom_skip.metadata.get("file_op_checks_skipped"))

        v_codex_upgraded = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="codex"),
            self.ctx,
            {
                "mode": "enforce",
                "harness_capabilities": {
                    "file_read": {"codex": "Read"},
                    "file_write": {"codex": "Write"},
                },
            },
        )
        self.assertEqual(v_codex_upgraded.action, "deny")
        self.assertEqual(v_codex_upgraded.metadata.get("check"), "cat")

        # Global & per-harness config.file_op_checks toggles (clean 1-line retirement path)
        v_retired = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="claude-code"),
            self.ctx,
            {"mode": "enforce", "file_op_checks": False},
        )
        self.assertEqual(v_retired.action, "allow")
        self.assertTrue(v_retired.metadata.get("file_op_checks_skipped"))

        v_retired_still_blocks_and = standing_order_guard.evaluate(
            self._shell_event("git status && git log", harness="claude-code"),
            self.ctx,
            {"mode": "enforce", "file_op_checks": False},
        )
        self.assertEqual(v_retired_still_blocks_and.action, "deny")
        self.assertEqual(v_retired_still_blocks_and.metadata.get("check"), "and")

        v_map_off = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="claude-code"),
            self.ctx,
            {"mode": "enforce", "file_op_checks": {"claude-code": False, "antigravity": True}},
        )
        self.assertEqual(v_map_off.action, "allow")
        v_map_on = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="antigravity"),
            self.ctx,
            {"mode": "enforce", "file_op_checks": {"claude-code": False, "antigravity": True}},
        )
        self.assertEqual(v_map_on.action, "deny")

    def test_quote_aware_scanner_allows_quoted_literals_across_commands(self) -> None:
        allowed_cmds = [
            "perl -e 'my $x = 1; print $x if $a && $b || $c;'",
            "perl -ne 'print if /foo/ && /bar/' file.txt",
            'python -c "a = 1; b = 2; print(a, b)"',
            "python3 -c 'import os; print(\"a && b || c; `x` $(y)\")'",
            "node -e 'const s = `x`; if (a && b || c) console.log(s);'",
            "jq -r '.a // .b; .c | select(.x and .y)' file.json",
            "grep -nE 'foo|bar;baz' file.txt",
            "grep -rn \"Don't use '&&' or '||'\" tests/",
            "grep -oE '`[^`]+`' docs/design.md | sort -u",
            'grep -E "^\\| \\`?REQ-" rfcs/*.md | wc -l',
            "gh pr list --jq '.[] | select(.state == \"OPEN\"); length'",
            'gh issue comment 1 --body "Fixed \\`abc\\` and \\$(not_cmd)"',
            "git grep 'a && b || c'",
            "git log --grep='foo; bar'",
            "git diff | sed 's/a;b/c/'",
            "printf '%s' '{\"msg\":\"a > b && c; d\"}'",
            'echo "a > b"',
            "echo $'foo\\'bar && baz; qux'",
            "find . -name '*.sh' -exec echo {} \\;",
            'echo "hello \\"a && b\\""',
            "bash scripts/check-pre-commit.sh",
            "bash -n scripts/setup.sh",
            "pwsh -NoProfile -File scripts/check-pre-commit.ps1",
            'grep "sh -c" scripts/foo.sh',
        ]
        for cmd in allowed_cmds:
            with self.subTest(allowed=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="antigravity"),
                    self.ctx,
                    {"mode": "enforce"},
                )
                self.assertEqual(verdict.action, "allow", f"False positive on {cmd!r}: {verdict.reason}")

    def test_quote_aware_scanner_catches_live_dq_exec_unclosed_and_subshell_wrappers(self) -> None:
        blocked_cases: list[tuple[str, str]] = [
            ("backtick", 'grep -nE "^(\\s*[*+]\\s|```)" file.md'),
            ("backtick", 'echo "hello `date`"'),
            ("backtick", 'echo "hello \\\\`date`"'),
            ("subshell", 'echo "hello $(whoami)"'),
            ("subshell", 'echo "hello \\\\$(whoami)"'),
            ("and", "echo 'foo\\' && echo pwned"),
            ("and", 'echo "foo\\\\" && echo pwned'),
            ("and", "echo 'unclosed && echo pwned"),
            ("semicolon", 'echo "unclosed; echo pwned'),
            ("awk", "awk '!/^\\|/ && length($0) > 80 { print NR }' file.md"),
            ("sed", "sed -i 's/a|b/c/' file.txt"),
            ("semicolon", "sh -c 'echo a; echo b'"),
            ("and", "bash -c 'git status && git log'"),
            ("or", "bash -lc 'a || b'"),
            ("subshell", "zsh -c 'echo $(date)'"),
            ("backtick", "dash -c 'echo `date`'"),
            ("semicolon", "ksh -c 'a; b'"),
            ("semicolon", "fish -c 'a; b'"),
            ("and", "ash -c 'a && b'"),
            ("and", 'cmd /c "echo a && echo b"'),
            ("semicolon", 'cmd.exe /c "echo a; echo b"'),
            ("and", "cmd /c \"echo 'a && b'\""),
            ("and", "pwsh -c 'git status && git log'"),
            ("or", "pwsh -NoProfile -Command 'a || b'"),
            ("subshell", "pwsh -c 'Write-Output $(Get-Date)'"),
            ("backtick", 'powershell.exe -Command "Write-Output `date`"'),
            ("backtick", "pwsh -NoProfile -Command 'bash -c \"echo `date`\"'"),
            ("and", "eval 'git status && git log'"),
            ("semicolon", 'eval "a; b"'),
            ("semicolon", "exec sh -c 'a; b'"),
            ("and", "xargs sh -c 'echo \"$1\" && ls' _"),
            ("semicolon", "echo foo | xargs -I{} bash -c 'echo {}; ls'"),
            ("and", "find . -name '*.txt' -exec sh -c 'echo \"$1\" && ls' _ {} \\;"),
            ("and", "/bin/sh -c 'a && b'"),
            ("and", "bash -c \"sh -c 'a && b'\""),
        ]
        for expected_check, cmd in blocked_cases:
            with self.subTest(expected=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="claude-code"),
                    self.ctx,
                    {"mode": "enforce"},
                )
                self.assertEqual(verdict.action, "deny", f"Expected deny({expected_check}) for {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

    def test_pwsh_semicolon_and_escape_backtick_exemption_preserved(self) -> None:
        """RFI e7bd-23: pwsh/powershell exempt `;` and PowerShell escape backticks, still block &&/||/$(/outer-DQ `."""
        allowed_pwsh = [
            "pwsh -NoProfile -Command '$a = 1; $b = 2'",
            "powershell -Command 'Write-Output 1; Write-Output 2'",
            'powershell.exe -NoProfile -Command \'$e = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile("path", [ref]$null, [ref]$e); if ($e) { $e }\'',
            "pwsh -NoProfile -Command 'Get-Command gh -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source'",
            # Real live Antigravity PS1 parser validation command (PowerShell escape backtick before ':')
            'pwsh -NoProfile -Command \'foreach ($p in @("scripts/aitools.ps1")) { $e = $null; if ($e) { Write-Error "$p`: $e"; exit 1 } }; "ALL PS1 PARSE OK"\'',
            'pwsh -NoProfile -Command \'Write-Host "line1`nline2"\'',
            'powershell -Command \'Write-Host "col1`tcol2"\'',
            'powershell.exe -NoProfile -Command \'Write-Error "$p`: $e"\'',
            'pwsh -NoProfile -Command "Write-Host \\`n"',
        ]
        for cmd in allowed_pwsh:
            with self.subTest(allowed=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="claude-code"),
                    self.ctx,
                    {"mode": "enforce"},
                )
                self.assertEqual(verdict.action, "allow", f"Expected allow for {cmd!r}: {verdict.reason}")

        blocked_pwsh: list[tuple[str, str]] = [
            ("semicolon", "pwsh; echo hi"),
            ("and", "pwsh -Command 'a; b' && echo done"),
            ("and", "pwsh -NoProfile -Command 'a && b'"),
            ("or", "pwsh -NoProfile -Command 'a || b'"),
            ("subshell", "pwsh -NoProfile -Command 'echo $(Get-Date)'"),
            # Unescaped backticks in outer double quotes still execute in the outer POSIX shell
            ("backtick", 'pwsh -NoProfile -Command "Write-Host `whoami`"'),
            # Nested POSIX shell inside pwsh still blocks backtick command substitution
            ("backtick", "pwsh -NoProfile -Command 'sh -c \"echo `date`\"'"),
        ]
        for expected_check, cmd in blocked_pwsh:
            with self.subTest(blocked=cmd, expected=expected_check):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="claude-code"),
                    self.ctx,
                    {"mode": "enforce"},
                )
                self.assertEqual(verdict.action, "deny")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

    def test_package_runner_positive_negative_and_default_observe_mode(self) -> None:
        # Default mode for package-runner is observe even under hook-level enforce (hook-rollout.md)
        v_default = standing_order_guard.evaluate(
            self._shell_event("npx markdownlint-cli2 README.md", harness="claude-code"),
            self.ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_default.action, "deny")
        self.assertEqual(v_default.mode, "observe")
        self.assertEqual(v_default.metadata.get("check"), "package-runner")
        self.assertIn("[WOULD-BLOCK]", v_default.context)
        self.assertEqual(
            v_default.telemetry,
            [{"type": "hook_warn", "src": "sog", "d": {"check": "package-runner", "mode": "observe"}}],
        )

        # Positive controls when package-runner is enforced (runs BEFORE _ALLOWLIST_EXACT so npm exec is caught!)
        positives = [
            "npx foo",
            "npx -y pkg@latest",
            "bunx biome check",
            "npm exec foo",
            "npm exec -- foo",
            "npm --yes exec -- foo",
            "npm -y x foo",
            "npm x foo",
            "npm --prefix /tmp/app exec -- foo",
            "FOO=1 npx foo",
            "env -u BAR bunx foo",
            "echo hi | npx foo",
            "/opt/homebrew/bin/npx foo",
            "npx.cmd foo",
            "npm.cmd exec foo",
            'sh -c "npx foo"',
            "pwsh -NoProfile -Command 'npx foo'",
            "exec npx foo",
            "command npx foo",
            'cmd /k "npx foo"',
        ]
        cfg_enforce = {"mode": "enforce", "check_modes": {"package-runner": "enforce"}}
        for cmd in positives:
            with self.subTest(positive=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="claude-code"),
                    self.ctx,
                    cfg_enforce,
                )
                self.assertEqual(verdict.action, "deny", f"Expected package-runner deny on {cmd!r}")
                self.assertEqual(verdict.mode, "enforce")
                self.assertEqual(verdict.metadata.get("check"), "package-runner")
                self.assertIn("Managed CLI Tools", verdict.reason)
                self.assertIn("Repair:", verdict.reason)
                self.assertIn("Retest:", verdict.reason)

        # Negative controls MUST allow cleanly
        negatives = [
            "command -v npx",
            "command -V bunx",
            "which npx",
            'grep -rn "npx" scripts/',
            'git log --grep="npx"',
            "npm test",
            "npm run build",
            "npm run exec",
            "npm view npx",
            "npm ci",
            "npm install",
            "bun test",
            'echo "never use npx or npm exec"',
            "pwsh -NoProfile -Command 'Get-Command npx -ErrorAction SilentlyContinue'",
        ]
        for cmd in negatives:
            with self.subTest(negative=cmd):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="claude-code"),
                    self.ctx,
                    cfg_enforce,
                )
                self.assertEqual(verdict.action, "allow", f"False positive package-runner on {cmd!r}: {verdict.reason}")

    def test_four_part_actionable_diagnostics_on_all_checks(self) -> None:
        sample_cmds = [
            ("scratch", "a\nb\nc\nd"),
            ("and", "git status && git log"),
            ("or", "git status || echo fail"),
            ("semicolon", "echo a; echo b"),
            ("subshell", 'git commit -m "$(cat msg.txt)"'),
            ("backtick", "echo `date`"),
            ("heredoc", "tee out.txt <<'EOF'\nhello\nEOF"),
            ("package-runner", "npx foo"),
            ("glob-rm", "rm *.tmp"),
            ("cat", "cat README.md"),
            ("head", "head -n 5 README.md"),
            ("tail", "tail -n 5 README.md"),
            ("sed", "sed -i 's/a/b/' file.txt"),
            ("awk", "awk '{print $1}' file.txt"),
            ("echo-redirect", "echo hi > out.txt"),
        ]
        cfg = {"mode": "enforce", "check_modes": {"package-runner": "enforce", "heredoc": "enforce"}}
        for check_name, cmd in sample_cmds:
            with self.subTest(check=check_name):
                verdict = standing_order_guard.evaluate(
                    self._shell_event(cmd, harness="claude-code"),
                    self.ctx,
                    cfg,
                )
                self.assertEqual(verdict.action, "deny")
                self.assertEqual(verdict.metadata.get("check"), check_name)
                self.assertIn("--:", verdict.reason)
                self.assertIn("Repair:", verdict.reason)
                self.assertIn("Retest:", verdict.reason)

    def test_glob_rm_caught_after_allowlisted_pipeline_segment_and_silent_allowlist_preserved(self) -> None:
        """glob-rm runs before first-word allowlist; git rm and allowlisted commands stay silent-allow."""
        v_pipe = standing_order_guard.evaluate(self._shell_event("git ls-files | xargs rm -rf *.tmp"), self.ctx, {})
        self.assertEqual(v_pipe.action, "deny")
        self.assertEqual(v_pipe.metadata.get("check"), "glob-rm")

        v_git_rm = standing_order_guard.evaluate(self._shell_event("git rm *.tmp"), self.ctx, {})
        self.assertEqual(v_git_rm.action, "allow")
        self.assertEqual(v_git_rm.telemetry, [])

        v_git_status = standing_order_guard.evaluate(self._shell_event("git status"), self.ctx, {})
        self.assertEqual(v_git_status.action, "allow")
        self.assertEqual(v_git_status.telemetry, [])

    def test_multiline_two_and_three_line_commands_split_segments_and_pipes_per_line(self) -> None:
        """Review Critical #1: unquoted newlines start new logical lines with isolated pipes/allowlists."""
        cfg = {"mode": "enforce", "check_modes": {"package-runner": "enforce", "heredoc": "enforce"}}
        bypasses: list[tuple[str, str]] = [
            ("package-runner", "echo ok\nnpx evil-pkg"),
            ("package-runner", "git status\nnpx evil-pkg"),
            ("glob-rm", "echo ok\nrm -rf *.tmp"),
            ("and", "echo ok\nsh -c 'git status && git log'"),
            ("cat", "echo ok\ncat README.md"),
            ("sed", "ls\nsed -i 's/a/b/' file.txt"),
            ("echo-redirect", "echo ok\necho pwned > out.txt"),
            ("cat", "cat README.md\necho hi | wc -l"),
            ("cat", "git status\ncat README.md"),
        ]
        for expected_check, cmd in bypasses:
            with self.subTest(expected_check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, cfg)
                self.assertEqual(verdict.action, "deny", f"Expected {expected_check} deny on {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

        # Clean 2-line allowlisted commands still silent-allow
        v_clean = standing_order_guard.evaluate(self._shell_event("git status\ngit branch"), self.ctx, cfg)
        self.assertEqual(v_clean.action, "allow")
        self.assertEqual(v_clean.telemetry, [])

        # Allowlisted line 1 + non-allowlisted safe line 2 -> allow with telemetry (not silent allowlist)
        v_mixed = standing_order_guard.evaluate(self._shell_event("git status\nls -la"), self.ctx, cfg)
        self.assertEqual(v_mixed.action, "allow")
        self.assertEqual(v_mixed.telemetry, [{"type": "hook_fire", "src": "sog", "d": {"result": "allow"}}])

        # Unquoted # shell comments on 2-3 line commands do not false-positive
        v_comment = standing_order_guard.evaluate(self._shell_event("# step 1; step 2\ngit status"), self.ctx, cfg)
        self.assertEqual(v_comment.action, "allow")

    def test_quoted_env_assignments_unwrap_cleanly(self) -> None:
        """Review Critical #2: FOO=\"1\" / HOME='/tmp/x' unwrap as env assignments, while \"FOO=1\" does not."""
        cfg = {"mode": "enforce", "check_modes": {"package-runner": "enforce"}}
        cases: list[tuple[str, str]] = [
            ("package-runner", 'FOO="1" npx foo'),
            ("package-runner", 'env FOO="1" npx foo'),
            ("and", "HOME='/tmp/x' sh -c 'git status && git log'"),
            ("glob-rm", 'DIR="/tmp" rm *.tmp'),
            ("cat", 'LC_ALL="C" cat README.md'),
            ("package-runner", "FOO=$'bar baz' bunx prettier"),
        ]
        for expected_check, cmd in cases:
            with self.subTest(expected_check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, cfg)
                self.assertEqual(verdict.action, "deny", f"Expected {expected_check} deny on {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

        # Quoted LHS is NOT an env assignment in POSIX -> should not treat 'npx' as command
        v_quoted_lhs = standing_order_guard.evaluate(self._shell_event('"FOO=1" npx'), self.ctx, cfg)
        self.assertEqual(v_quoted_lhs.action, "allow")

        # Env-prefixed single-line read-only sed -n (#82) allowed
        v_env_sed = standing_order_guard.evaluate(
            self._shell_event("LC_ALL=C sed -n '1,5p' file.txt"),
            self.ctx,
            cfg,
        )
        self.assertEqual(v_env_sed.action, "allow")

    def test_subshell_wrapper_option_variants_here_strings_env_split_and_ansi_c(self) -> None:
        """Review Important #1 & Minor #1: wrapper flags, here-strings, pwsh/cmd variants, env -S, ANSI-C."""
        cfg = {"mode": "enforce", "check_modes": {"package-runner": "enforce"}}
        positives: list[tuple[str, str]] = [
            ("and", "sh -c -- 'git status && git log'"),
            ("and", "bash --norc -c 'git status && git log'"),
            ("and", "bash --noprofile --norc -c 'git status && git log'"),
            ("and", "bash +e -c 'git status && git log'"),
            ("and", "bash -O extglob -c 'git status && git log'"),
            ("and", "bash <<< 'git status && git log'"),
            ("package-runner", "zsh <<< 'npx foo'"),
            ("and", "pwsh -Command:'Get-Item a && Get-Item b'"),
            ("and", "pwsh -NoProfile 'Get-Item a && Get-Item b'"),
            ("and", 'cmd /c"echo a && echo b"'),
            ("package-runner", 'env -S "npx foo"'),
            ("and", """env -S "sh -c 'git status && git log'" """),
            ("scratch", "sh -c $'a\\nb\\nc\\nd'"),
            ("package-runner", "sh -c $'echo ok\\nnpx foo'"),
            ("and", "sh -c $'echo a \\x26\\x26 echo b'"),
        ]
        for expected_check, cmd in positives:
            with self.subTest(expected_check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, cfg)
                self.assertEqual(verdict.action, "deny", f"Expected {expected_check} deny on {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

        # Negative controls: pwsh running a .ps1 file and non-shell here-strings still allow
        for safe_cmd in (
            "pwsh -NoProfile scripts/check-pre-commit.ps1",
            "pwsh -NoProfile -Command:'$a = 1; $b = 2'",
            "python3 - <<< 'a && b'",
            "grep foo <<< 'a && b'",
        ):
            with self.subTest(safe_cmd=safe_cmd):
                v_safe = standing_order_guard.evaluate(self._shell_event(safe_cmd), self.ctx, cfg)
                self.assertEqual(v_safe.action, "allow", f"False positive on {safe_cmd!r}: {v_safe.reason}")

    def test_redirections_grouping_control_tokens_and_fd_redirects(self) -> None:
        """Review Important #2 & Minor #3: >|, prefix redirects, (...), &, !, builtin, and FD-only redirects."""
        cfg = {"mode": "enforce", "check_modes": {"package-runner": "enforce"}}
        positives: list[tuple[str, str]] = [
            ("cat", "cat README.md >| out.txt"),
            ("sed", "sed -i 's/a/b/' file.txt >| /dev/null"),
            ("package-runner", "</dev/null npx foo"),
            ("and", "</dev/null sh -c 'git status && git log'"),
            ("cat", "<README.md cat"),
            ("package-runner", "2>/dev/null npx foo"),
            ("echo-redirect", ">out.txt echo hello"),
            ("package-runner", "(npx foo)"),
            ("cat", "(cat README.md)"),
            ("glob-rm", "(rm *.tmp)"),
            ("and", "(sh -c 'git status && git log')"),
            ("package-runner", "echo a & npx foo"),
            ("package-runner", "! npx foo"),
            ("and", "builtin eval 'git status && git log'"),
        ]
        for expected_check, cmd in positives:
            with self.subTest(expected_check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, cfg)
                self.assertEqual(verdict.action, "deny", f"Expected {expected_check} deny on {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

        # FD-only redirects (>&2, 1>&2) are not file writes
        for safe_cmd in ('echo "error" >&2', "printf 'warn\\n' 1>&2"):
            with self.subTest(safe_cmd=safe_cmd):
                v_safe = standing_order_guard.evaluate(self._shell_event(safe_cmd), self.ctx, cfg)
                self.assertEqual(v_safe.action, "allow", f"False positive on {safe_cmd!r}: {v_safe.reason}")

    def test_round2_minor_polishes_trailing_bg_file_ops_and_drive_prefix_escaped_quotes(self) -> None:
        """Review Round-2 Minor #1 & #2: allowlisted seg0 + & trailing file-op; x:\\\" / x:\\' escaped quotes."""
        cfg = {"mode": "enforce"}
        cases: list[tuple[str, str]] = [
            ("cat", "git status & cat README.md"),
            ("sed", "git status & sed -i 's/a/b/' file.txt"),
            ("echo-redirect", "git status & echo hi > out.txt"),
            ("cat", "(git status) (cat README.md)"),
            ("and", 'echo x:\\" && echo pwned && echo "a"'),
            ("and", "echo x:\\' && echo pwned && echo 'a'"),
        ]
        for expected_check, cmd in cases:
            with self.subTest(expected_check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, cfg)
                self.assertEqual(verdict.action, "deny", f"Expected {expected_check} deny on {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

        # Allowlisted seg0 + non-allowlisted safe seg1 -> allow with telemetry (not silent allowlist)
        v_bg_safe = standing_order_guard.evaluate(self._shell_event("git status & ls"), self.ctx, cfg)
        self.assertEqual(v_bg_safe.action, "allow")
        self.assertEqual(v_bg_safe.telemetry, [{"type": "hook_fire", "src": "sog", "d": {"result": "allow"}}])

    def test_unquoted_windows_paths_and_npm_sudo_flags(self) -> None:
        """Review Important #3 & #4: unquoted C:\\... paths and npm -p/--call/--location, sudo --user."""
        cfg = {"mode": "enforce", "check_modes": {"package-runner": "enforce"}}
        positives: list[tuple[str, str]] = [
            ("and", r'C:\Windows\System32\cmd.exe /c "echo a && echo b"'),
            ("package-runner", r"C:\nodejs\npx.cmd prettier --check ."),
            ("package-runner", "npm -p exec foo"),
            ("package-runner", 'npm --call "x" exec foo'),
            ("package-runner", "npm --location user exec foo"),
            ("package-runner", "npm -L user x foo"),
            ("package-runner", "sudo --user root npx foo"),
            ("package-runner", "sudo --chdir /tmp bunx foo"),
        ]
        for expected_check, cmd in positives:
            with self.subTest(expected_check=expected_check, cmd=cmd):
                verdict = standing_order_guard.evaluate(self._shell_event(cmd), self.ctx, cfg)
                self.assertEqual(verdict.action, "deny", f"Expected {expected_check} deny on {cmd!r}")
                self.assertEqual(verdict.metadata.get("check"), expected_check)

    def test_heredoc_universal_check_observe_default_and_negative_controls(self) -> None:
        """Review Important #6 / Objective 1: heredoc universal check (observe default; 4+ lines still hit scratch)."""
        # Default mode for heredoc is observe (safe rollout per hook-rollout.md)
        v_obs = standing_order_guard.evaluate(
            self._shell_event("tee out.txt <<'EOF'\nhello\nEOF", harness="codex"),
            self.ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_obs.action, "deny")
        self.assertEqual(v_obs.mode, "observe")
        self.assertEqual(v_obs.metadata.get("check"), "heredoc")
        self.assertIn("heredoc", v_obs.reason.lower())

        # Enforced across ALL harnesses including Codex on 1-3 line heredocs
        cfg_enf = {"mode": "enforce", "check_modes": {"heredoc": "enforce"}}
        for harness in ("claude-code", "antigravity", "codex"):
            for cmd in (
                "tee out.txt <<'EOF'\nhello\nEOF",
                "sh <<EOF\necho hi\nEOF",
                "cat <<-EOF\nhello\nEOF",
            ):
                with self.subTest(harness=harness, cmd=cmd):
                    v = standing_order_guard.evaluate(self._shell_event(cmd, harness=harness), self.ctx, cfg_enf)
                    self.assertEqual(v.action, "deny")
                    self.assertEqual(v.mode, "enforce")
                    self.assertEqual(v.metadata.get("check"), "heredoc")

        # 4+ line heredocs still trigger scratch first (enforce by default)
        v_scratch = standing_order_guard.evaluate(
            self._shell_event("cat <<'EOF'\nline1\nline2\nEOF"),
            self.ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_scratch.action, "deny")
        self.assertEqual(v_scratch.mode, "enforce")
        self.assertEqual(v_scratch.metadata.get("check"), "scratch")

        # Quoted << and non-shell <<< here-strings do NOT trigger heredoc
        for safe_cmd in (
            "python3 -c 'print(1 << 4)'",
            'grep "<<" file.py',
            "perl -e 'print 1 << 2'",
            "grep foo <<< 'hello world'",
        ):
            with self.subTest(safe_cmd=safe_cmd):
                v_ok = standing_order_guard.evaluate(self._shell_event(safe_cmd), self.ctx, cfg_enf)
                self.assertEqual(v_ok.action, "allow", f"False positive heredoc on {safe_cmd!r}: {v_ok.reason}")

    def test_disk_manifest_capability_loading_cache_invalidation_and_corrupt_fallback(self) -> None:
        """Review Important #5: disk-loaded hooks-manifest.json capabilities + cache invalidation + corrupt JSON."""
        temp_hooks = self.tmp_path / "disk-hooks"
        _write_manifest(
            temp_hooks,
            hooks=[],
            capabilities={
                "file_read": {"custom-shell-only": "", "claude-code": ""},
                "file_write": {"custom-shell-only": "Edit", "claude-code": "Write|Edit"},
            },
        )
        disk_ctx = build_runtime_context(
            "custom-shell-only",
            hooks_root=temp_hooks,
            cwd=self.nogit,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

        # Disk manifest marks custom-shell-only and claude-code without file_read -> skip cat
        v_custom = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="custom-shell-only"),
            disk_ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_custom.action, "allow")
        self.assertTrue(v_custom.metadata.get("file_op_checks_skipped"))

        v_cc_override = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="claude-code"),
            disk_ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_cc_override.action, "allow")
        self.assertTrue(v_cc_override.metadata.get("file_op_checks_skipped"))

        # Mutate manifest on disk (distinct size/mtime) -> cache invalidates and now blocks cat
        _write_manifest(
            temp_hooks,
            hooks=[],
            capabilities={
                "file_read": {"custom-shell-only": "ReadFile", "claude-code": "Read"},
                "file_write": {"custom-shell-only": "WriteFile", "claude-code": "Write|Edit"},
            },
        )
        v_reloaded = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="custom-shell-only"),
            disk_ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_reloaded.action, "deny")
        self.assertEqual(v_reloaded.metadata.get("check"), "cat")

        # Corrupt JSON on disk -> fails open cleanly to _DEFAULT_HARNESS_FILE_CAPABILITIES
        (temp_hooks / "hooks-manifest.json").write_text("{not valid json", encoding="utf-8")
        v_corrupt_cc = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="claude-code"),
            disk_ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_corrupt_cc.action, "deny")
        v_corrupt_codex = standing_order_guard.evaluate(
            self._shell_event("cat README.md", harness="codex"),
            disk_ctx,
            {"mode": "enforce"},
        )
        self.assertEqual(v_corrupt_codex.action, "allow")


class StandingOrderGuardDispatchE2ETests(unittest.TestCase):
    """Cross-harness E2E tests through dispatch.py (Review Focus #4 & wire formats)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _sog_manifest(self, mode: str | dict[str, str]) -> None:
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "standing-order-guard",
                    "event": "pre_tool_use",
                    "group": "guards",
                    "capabilities": ["shell"],
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "mode": mode,
                }
            ],
        )

    def test_sog_allows_grep_and_find_on_antigravity(self) -> None:
        """Review Focus #4 / Incident #51: grep and find allow on Antigravity; && blocks."""
        self._sog_manifest("enforce")

        for cmd in ("grep -rn foo scripts/", "find shared/hooks -name '*.sh'"):
            with self.subTest(command=cmd):
                payload = {
                    "conversationId": "agy-conv-51",
                    "workspacePaths": [str(self.repo)],
                    "toolCall": {
                        "id": "tc-1",
                        "name": "run_command",
                        "args": {"CommandLine": cmd, "toolSummary": "Search files"},
                    },
                }
                rc, out, err = _run_dispatch(
                    harness="antigravity",
                    native_event="PreToolUse",
                    payload=payload,
                    hooks_root=self.hooks_root,
                    home_dir=self.home,
                )
                self.assertEqual(rc, 0)
                self.assertEqual(err, "")
                self.assertEqual(json.loads(out), {"decision": "allow"})

        # Combining grep && find MUST still trigger the 'and' check
        compound_payload = {
            "conversationId": "agy-conv-51",
            "workspacePaths": [str(self.repo)],
            "toolCall": {
                "id": "tc-2",
                "name": "run_command",
                "args": {"CommandLine": "grep -rn foo && find .", "toolSummary": "Compound search"},
            },
        }
        rc, out, err = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload=compound_payload,
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed = json.loads(out)
        self.assertEqual(parsed["decision"], "deny")
        self.assertIn("&&", parsed["reason"])
        self.assertIn("run_command", parsed["reason"])

    def test_sog_ignores_metadata_subshell(self) -> None:
        """Review Focus #4: $(...) / backticks in non-command metadata must NOT block."""
        self._sog_manifest("enforce")

        agy_payload = {
            "conversationId": "agy-conv-meta",
            "workspacePaths": [str(self.repo)],
            "toolCall": {
                "id": "tc-meta",
                "name": "run_command",
                "args": {
                    "CommandLine": "git status",
                    "toolSummary": "Check $(branch) and `tag`",
                },
            },
        }
        rc, out, err = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload=agy_payload,
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(json.loads(out), {"decision": "allow"})

        # Also verify Claude Code description metadata with $(...) and backticks
        cc_payload = {
            "session_id": "cc-meta-1",
            "cwd": str(self.repo),
            "hook_event_name": "PreToolUse",
            "tool_name": "Bash",
            "tool_input": {
                "command": "git status",
                "description": "Inspect $(branch) and `tag` status",
            },
        }
        rc_cc, out_cc, err_cc = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload=cc_payload,
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cc, 0)
        self.assertEqual(out_cc, "")
        self.assertEqual(err_cc, "")

    def test_cross_harness_enforce_deny_wire_formats(self) -> None:
        self._sog_manifest("enforce")

        # 1. Claude Code: exit 2 + stderr, empty stdout
        cc_payload = {
            "session_id": "cc-1",
            "cwd": str(self.repo),
            "hook_event_name": "PreToolUse",
            "tool_name": "Bash",
            "tool_input": {"command": "git status && git log"},
        }
        rc, out, err = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload=cc_payload,
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 2)
        self.assertEqual(out, "")
        self.assertEqual(
            err.strip(),
            "USO: Simple Bash commands only --: Don't use '&&' to chain commands. "
            "Repair: make separate Bash tool calls instead (for git in another repo, use "
            "'git -C /path' instead of 'cd /path && git'). "
            "Retest: re-run each step as its own Bash call.",
        )

        # 2. Antigravity: exit 0 + {"decision":"deny","reason":...}, zero foreign keys
        agy_payload = {
            "conversationId": "agy-1",
            "workspacePaths": [str(self.repo)],
            "toolCall": {
                "id": "tc-deny",
                "name": "run_command",
                "args": {"CommandLine": "git status && git log"},
            },
        }
        rc, out, err = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload=agy_payload,
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        agy_json = json.loads(out)
        self.assertEqual(set(agy_json.keys()), {"decision", "reason"})
        self.assertEqual(agy_json["decision"], "deny")
        self.assertIn("run_command", agy_json["reason"])

        # 3. Cursor: exit 0 + {"permission":"deny","user_message":...,"agent_message":...}
        cur_payload = {
            "conversation_id": "cur-1",
            "cwd": str(self.repo),
            "hook_event_name": "preToolUse",
            "tool_name": "Shell",
            "tool_input": {"command": "git status && git log"},
        }
        rc, out, err = _run_dispatch(
            harness="cursor",
            native_event="preToolUse",
            payload=cur_payload,
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        cur_json = json.loads(out)
        self.assertEqual(set(cur_json.keys()), {"permission", "user_message", "agent_message"})
        self.assertEqual(cur_json["permission"], "deny")
        self.assertIn("Shell", cur_json["agent_message"])

    def test_observe_mode_pending_context_queueing_antigravity_and_cursor(self) -> None:
        self._sog_manifest({"claude-code": "enforce", "antigravity": "observe", "cursor": "observe"})

        # Antigravity observe: PreToolUse allows & queues; next PreInvocation drains once
        agy_sid = "agy-obs-1"
        rc, out, err = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-obs",
                    "name": "run_command",
                    "args": {"CommandLine": "git status && git log"},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(json.loads(out), {"decision": "allow"})

        # Verify observe log line and hook_warn telemetry were written
        log_file = self.home / ".aitools" / "logs" / "standing-order-guard.log"
        self.assertTrue(log_file.is_file())
        self.assertIn("[WOULD-BLOCK]", log_file.read_text(encoding="utf-8"))

        events_file = self.repo / ".scratch" / f"session-{agy_sid}" / "events.jsonl"
        self.assertTrue(events_file.is_file())
        ev_records = [json.loads(line) for line in events_file.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertTrue(
            any(r.get("type") == "hook_warn" and r.get("src") == "sog" and r.get("d", {}).get("check") == "and" for r in ev_records)
        )

        # Next PreInvocation drains queued context into injectSteps
        rc_pre, out_pre, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "invocationNum": 1,
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_pre, 0)
        pre_json = json.loads(out_pre)
        self.assertIn("injectSteps", pre_json)
        injected = pre_json["injectSteps"][0]["systemMessage"]["systemMessage"]
        self.assertIn("&&", injected)

        # Second PreInvocation has nothing left to drain (single-drain invariant)
        rc_pre2, out_pre2, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "invocationNum": 2,
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_pre2, 0)
        self.assertEqual(json.loads(out_pre2), {})

        # Cursor observe: preToolUse allows & queues; next postToolUse drains into additional_context
        cur_sid = "cur-obs-1"
        rc_cur, out_cur, err_cur = _run_dispatch(
            harness="cursor",
            native_event="preToolUse",
            payload={
                "conversation_id": cur_sid,
                "cwd": str(self.repo),
                "hook_event_name": "preToolUse",
                "tool_name": "Shell",
                "tool_input": {"command": "git status && git log"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cur, 0)
        self.assertEqual(err_cur, "")
        self.assertEqual(json.loads(out_cur), {"permission": "allow"})

        rc_post, out_post, _ = _run_dispatch(
            harness="cursor",
            native_event="postToolUse",
            payload={
                "conversation_id": cur_sid,
                "cwd": str(self.repo),
                "hook_event_name": "postToolUse",
                "tool_name": "Shell",
                "tool_input": {"command": "git status && git log"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_post, 0)
        post_json = json.loads(out_post)
        self.assertIn("additional_context", post_json)
        self.assertIn("&&", post_json["additional_context"])

    def test_codex_dispatch_skips_file_ops_but_enforces_universal_checks(self) -> None:
        """E2E through dispatch.py: disk manifest capabilities skip file ops on Codex, enforce on Claude."""
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "standing-order-guard",
                    "event": "pre_tool_use",
                    "group": "guards",
                    "capabilities": ["shell"],
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "mode": "enforce",
                    "config": {
                        "file_op_checks": "auto",
                        "file_op_require_capabilities": ["file_read", "file_write"],
                    },
                }
            ],
            capabilities={
                "shell": {"claude-code": "Bash", "codex": "Bash"},
                "file_read": {"claude-code": "Read", "codex": ""},
                "file_write": {"claude-code": "Write|Edit", "codex": "Edit|Write"},
            },
        )

        # Codex reading with cat -> allowed (disk manifest capabilities.file_read.codex == "")
        rc_cat, out_cat, err_cat = _run_dispatch(
            harness="codex",
            native_event="PreToolUse",
            payload={
                "session_id": "cx-sog-1",
                "cwd": str(self.repo),
                "tool_name": "Bash",
                "tool_input": {"command": "cat README.md"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cat, 0)
        self.assertEqual(out_cat, "")
        self.assertEqual(err_cat, "")

        # Claude Code reading with cat against the same disk manifest -> blocked with exit 2
        rc_cc_cat, out_cc_cat, err_cc_cat = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "cc-sog-cap-1",
                "cwd": str(self.repo),
                "hook_event_name": "PreToolUse",
                "tool_name": "Bash",
                "tool_input": {"command": "cat README.md"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cc_cat, 2)
        self.assertEqual(out_cc_cat, "")
        self.assertIn("'cat'", err_cc_cat)

        # Codex chaining with && -> still blocked with exit 2 + stderr
        rc_and, out_and, err_and = _run_dispatch(
            harness="codex",
            native_event="PreToolUse",
            payload={
                "session_id": "cx-sog-1",
                "cwd": str(self.repo),
                "tool_name": "Bash",
                "tool_input": {"command": "git status && git log"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_and, 2)
        self.assertEqual(out_and, "")
        self.assertIn("&&", err_and)

    def test_codex_real_manifest_skips_cat_sed_and_observes_and_and_spawn_agent(self) -> None:
        """Real hooks-manifest.json keeps standing-order-guard Codex-safe while flagging && and spawn_agent."""
        real_hooks_root = REPO_ROOT / "shared" / "hooks"
        manifest = json.loads((real_hooks_root / "hooks-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["capabilities"]["file_read"]["codex"], "")
        self.assertEqual(manifest["capabilities"]["file_write"]["codex"], "apply_patch|Edit|Write")
        self.assertEqual(manifest["capabilities"]["subagent"]["codex"], "spawn_agent|Agent|Task")

        # Codex cat & sed -> allowed cleanly (file_read.codex == "")
        for cmd in ("cat README.md", "sed -i 's/a/b/' README.md"):
            rc_ok, out_ok, err_ok = _run_dispatch(
                harness="codex",
                native_event="PreToolUse",
                payload={
                    "session_id": "cx-real-sog",
                    "cwd": str(self.repo),
                    "tool_name": "Bash",
                    "tool_input": {"command": cmd},
                },
                hooks_root=real_hooks_root,
                home_dir=self.home,
                group="shell",
            )
            self.assertEqual((rc_ok, out_ok, err_ok), (0, "", ""), f"cmd={cmd!r}")

        # Codex && -> observe-mode advisory via PreToolUse additionalContext
        rc_and, out_and, err_and = _run_dispatch(
            harness="codex",
            native_event="PreToolUse",
            payload={
                "session_id": "cx-real-sog",
                "cwd": str(self.repo),
                "tool_name": "Bash",
                "tool_input": {"command": "git status && git log"},
            },
            hooks_root=real_hooks_root,
            home_dir=self.home,
            group="shell",
        )
        self.assertEqual(rc_and, 0)
        self.assertEqual(err_and, "")
        parsed_and = json.loads(out_and)
        self.assertEqual(parsed_and["hookSpecificOutput"]["hookEventName"], "PreToolUse")
        self.assertIn("&&", parsed_and["hookSpecificOutput"]["additionalContext"])

        # Codex spawn_agent -> observe-mode delegation-duty-guard reminder
        rc_sa, out_sa, err_sa = _run_dispatch(
            harness="codex",
            native_event="PreToolUse",
            payload={
                "session_id": "cx-real-ddg",
                "cwd": str(self.repo),
                "tool_name": "spawn_agent",
                "tool_input": {"prompt": "Quickly fix the bug"},
            },
            hooks_root=real_hooks_root,
            home_dir=self.home,
            group="subagent",
        )
        self.assertEqual(rc_sa, 0)
        self.assertEqual(err_sa, "")
        parsed_sa = json.loads(out_sa)
        self.assertEqual(parsed_sa["hookSpecificOutput"]["hookEventName"], "PreToolUse")
        self.assertIn("spawn_agent:", parsed_sa["hookSpecificOutput"]["additionalContext"])

    def test_concurrent_pretooluse_order_independence_dispatch_rfc0017_req_hen_016(self) -> None:
        """RFC-0017 REQ-HEN-016: standing-order-guard + sibling advisor yield same decision in both orders."""
        import types

        def advisory_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> Any:
            del event, ctx, config
            from ait_hooks.ir import HookVerdict

            return HookVerdict(
                hook_id="sibling-advisor",
                action="allow",
                mode="observe",
                context="Advisory note from sibling hook",
                telemetry=[{"type": "hook_warn", "src": "sib", "d": {"note": "adv"}}],
            )

        mod_name = "_ait_test_sibling_pretooluse_advisor"
        mod = types.ModuleType(mod_name)
        mod.evaluate = advisory_hook  # type: ignore[attr-defined]
        sys.modules[mod_name] = mod
        self.addCleanup(sys.modules.pop, mod_name, None)

        sog_entry = {
            "id": "standing-order-guard",
            "event": "pre_tool_use",
            "group": "shell",
            "capabilities": ["shell"],
            "harnesses": ["*"],
            "runner": "python",
            "module": "ait_hooks.hooks.standing_order_guard",
            "mode": "enforce",
        }
        adv_entry = {
            "id": "sibling-advisor",
            "event": "pre_tool_use",
            "group": "shell",
            "capabilities": ["shell"],
            "harnesses": ["*"],
            "runner": "python",
            "module": mod_name,
            "mode": "observe",
        }

        harness_cases = [
            (
                "claude-code",
                "PreToolUse",
                {
                    "session_id": "perm-cc",
                    "cwd": str(self.repo),
                    "tool_name": "Bash",
                    "tool_input": {"command": "git status && git log"},
                },
            ),
            (
                "antigravity",
                "PreToolUse",
                {
                    "conversationId": "perm-agy",
                    "workspacePaths": [str(self.repo)],
                    "toolCall": {
                        "id": "tc-perm",
                        "name": "run_command",
                        "args": {"CommandLine": "git status && git log"},
                    },
                },
            ),
            (
                "cursor",
                "preToolUse",
                {
                    "conversation_id": "perm-cur",
                    "cwd": str(self.repo),
                    "tool_name": "Shell",
                    "tool_input": {"command": "git status && git log"},
                },
            ),
            (
                "codex",
                "PreToolUse",
                {
                    "session_id": "perm-cx",
                    "cwd": str(self.repo),
                    "tool_name": "Bash",
                    "tool_input": {"command": "git status && git log"},
                },
            ),
        ]

        for harness, native_event, payload in harness_cases:
            with self.subTest(harness=harness):
                results: list[tuple[int, str, str]] = []
                for order in ([sog_entry, adv_entry], [adv_entry, sog_entry]):
                    _write_manifest(self.hooks_root, order)
                    results.append(
                        _run_dispatch(
                            harness=harness,
                            native_event=native_event,
                            payload=payload,
                            hooks_root=self.hooks_root,
                            home_dir=self.home,
                            group="shell",
                        )
                    )
                self.assertEqual(
                    results[0],
                    results[1],
                    f"Order-dependent dispatch output on {harness}: {results[0]!r} vs {results[1]!r}",
                )


class GlossarySkillGuardTests(unittest.TestCase):
    """Unit & E2E tests for glossary_skill_guard across Claude, Grok, Antigravity, Cursor."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "glossary-skill-guard",
                    "event": "pre_tool_use",
                    "group": "guards",
                    "capabilities": ["file_read", "file_search"],
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.glossary_skill_guard",
                    "mode": "observe",
                }
            ],
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_unit_glossary_matches_and_telemetry(self) -> None:
        ctx = build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        for path_str, cwd_str, expected_base in (
            ("/x/registries/glossary.json", str(self.repo), "glossary.json"),
            ("C:\\repos\\aitools\\registries\\glossary.json", str(self.repo), "glossary.json"),
            ("registries/glossary.json", "", "glossary.json"),
            ("registries/glossary.json", str(self.repo), "glossary.json"),
            ("registries\\glossary.json", "", "glossary.json"),
            ("REGISTRIES/GLOSSARY.JSON", "", "GLOSSARY.JSON"),
        ):
            with self.subTest(path=path_str, cwd=cwd_str):
                ev = CanonicalEvent(
                    harness="claude-code",
                    event="pre_tool_use",
                    cwd=cwd_str,
                    capability="file_read",
                    native_tool="Read",
                    file_path=path_str,
                )
                verdict = glossary_skill_guard.evaluate(ev, ctx, {"mode": "observe"})
                self.assertEqual(verdict.hook_id, "glossary-skill-guard")
                self.assertEqual(verdict.action, "allow")
                self.assertEqual(verdict.mode, "observe")
                self.assertIn("/glossary skill", verdict.context)
                self.assertEqual(
                    verdict.telemetry,
                    [{"type": "hook_warn", "src": "gsg", "d": {"target": expected_base}}],
                )

    def test_unit_unrelated_file_is_silent_allow(self) -> None:
        ctx = build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        for path_str in (
            ".claude/rules/glossary.md",
            str(self.repo / ".claude" / "rules" / "glossary.md"),
            "shared/rules/glossary.md",
            "/x/reference/glossary.md",
            "glossary.md",
            "/x/other/glossary.json",
            "/x/my-registries/glossary.json",
            "glossary.json",
            "/x/registries/tool-ops.json",
            "/x/shared/hooks/glossary-skill-guard.sh",
            "/x/registries/glossary.json\x00",
            "",
        ):
            with self.subTest(path=path_str):
                ev = CanonicalEvent(
                    harness="claude-code",
                    event="pre_tool_use",
                    cwd=str(self.repo),
                    capability="file_read",
                    native_tool="Read",
                    file_path=path_str,
                )
                verdict = glossary_skill_guard.evaluate(ev, ctx, {})
                self.assertEqual(verdict.action, "allow")
                self.assertEqual(verdict.context, "")
                self.assertEqual(verdict.telemetry, [])

    def test_symlink_resolution_and_loop_fail_closed(self) -> None:
        """Symlinks resolving to registries/glossary.json fire; loops & >40 hops fail closed silently."""
        ctx = build_runtime_context(
            "antigravity",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        reg_dir = self.repo / "registries"
        reg_sub = reg_dir / "sub"
        reg_sub.mkdir(parents=True)
        real_glossary = reg_dir / "glossary.json"
        real_glossary.write_text('{"terms": []}\n', encoding="utf-8")

        alias_link = self.repo / "alias.json"
        try:
            alias_link.symlink_to(Path("registries") / "glossary.json")
        except OSError:
            if os.name == "nt":
                self.skipTest("symlinks require privilege on this Windows host")
            raise

        link_src = self.repo / "linkSrc"
        link_src.symlink_to(Path("registries") / "sub", target_is_directory=True)

        (self.repo / "a" / "b").mkdir(parents=True)
        link_sub = self.repo / "linkSub"
        link_sub.symlink_to(Path("a") / "b", target_is_directory=True)
        dang_link = self.repo / "dang"
        dang_link.symlink_to(Path("linkSub") / ".." / "registries" / "glossary.json")

        outside = self.tmp_path / "outside"
        outside.mkdir()
        orig_cwd = os.getcwd()
        try:
            os.chdir(outside)
            for rel_target in ("alias.json", "linkSrc/../glossary.json", "dang"):
                with self.subTest(target=rel_target):
                    ev = CanonicalEvent(
                        harness="antigravity",
                        event="pre_tool_use",
                        cwd=str(self.repo),
                        capability="file_read",
                        native_tool="read_file",
                        file_path=rel_target,
                    )
                    verdict = glossary_skill_guard.evaluate(ev, ctx, {"mode": "observe"})
                    self.assertEqual(verdict.action, "allow")
                    self.assertIn("/glossary skill", verdict.context)
                    self.assertEqual(
                        verdict.telemetry,
                        [{"type": "hook_warn", "src": "gsg", "d": {"target": "glossary.json"}}],
                    )
        finally:
            os.chdir(orig_cwd)

        # Symlink loop fails closed safely as silent allow (no crash)
        loop_link = self.repo / "loop.json"
        loop_link.symlink_to(Path("loop.json"))
        v_loop = glossary_skill_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="pre_tool_use",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(loop_link),
            ),
            ctx,
            {"mode": "observe"},
        )
        self.assertEqual(v_loop.action, "allow")
        self.assertEqual(v_loop.context, "")
        self.assertEqual(v_loop.telemetry, [])

        # >40 hop chain fails closed safely as silent allow (no crash)
        chain_dir = self.repo / "hop_chain"
        chain_dir.mkdir()
        prev = str(real_glossary)
        for idx in range(41):
            hop = chain_dir / f"h{idx}"
            hop.symlink_to(Path(prev))
            prev = f"h{idx}"
        v_hops = glossary_skill_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="pre_tool_use",
                cwd=str(chain_dir),
                capability="file_read",
                native_tool="read_file",
                file_path="h40",
            ),
            ctx,
            {"mode": "observe"},
        )
        self.assertEqual(v_hops.action, "allow")
        self.assertEqual(v_hops.context, "")
        self.assertEqual(v_hops.telemetry, [])

    def test_cross_harness_dispatch_claude_grok_antigravity_cursor(self) -> None:
        # 1. Claude Code Read (file_path) & Grep (path) on governed registries/glossary.json
        for tool, key, target in (
            ("Read", "file_path", "/x/registries/glossary.json"),
            ("Grep", "path", "/x/registries/glossary.json"),
            # 2. Grok Build compat: read_file (target_file) & grep (path)
            ("read_file", "target_file", "/x/registries/glossary.json"),
            ("grep", "path", "/x/registries/glossary.json"),
        ):
            with self.subTest(harness="claude-code", tool=tool, target=target):
                rc, out, _ = _run_dispatch(
                    harness="claude-code",
                    native_event="PreToolUse",
                    payload={
                        "session_id": "gsg-cc-1",
                        "cwd": str(self.repo),
                        "hook_event_name": "PreToolUse",
                        "tool_name": tool,
                        "tool_input": {key: target, "pattern": "term"},
                    },
                    hooks_root=self.hooks_root,
                    home_dir=self.home,
                )
                self.assertEqual(rc, 0)
                parsed = json.loads(out)
                hso = parsed["hookSpecificOutput"]
                self.assertEqual(hso["hookEventName"], "PreToolUse")
                self.assertIn("/glossary skill", hso["additionalContext"])

        # Mandatory repo rule .claude/rules/glossary.md MUST stay completely silent (Claude & Antigravity)
        rule_glossary = str(self.repo / ".claude" / "rules" / "glossary.md")
        rc_rule_cc, out_rule_cc, err_rule_cc = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "gsg-rule-cc",
                "cwd": str(self.repo),
                "hook_event_name": "PreToolUse",
                "tool_name": "Read",
                "tool_input": {"file_path": rule_glossary},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_rule_cc, 0)
        self.assertEqual(out_rule_cc, "")
        self.assertEqual(err_rule_cc, "")

        agy_rule_sid = "gsg-rule-agy"
        rc_rule_agy, out_rule_agy, err_rule_agy = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload={
                "conversationId": agy_rule_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-rule-1",
                    "name": "read_file",
                    "args": {"Path": rule_glossary},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_rule_agy, 0)
        self.assertEqual(err_rule_agy, "")
        self.assertEqual(json.loads(out_rule_agy), {"decision": "allow"})
        rc_rule_pre, out_rule_pre, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={"conversationId": agy_rule_sid, "workspacePaths": [str(self.repo)], "invocationNum": 1},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_rule_pre, 0)
        self.assertEqual(json.loads(out_rule_pre), {})

        # transcript_path ending in glossary.json must NOT trigger
        rc_t, out_t, err_t = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "gsg-cc-2",
                "cwd": str(self.repo),
                "transcript_path": "/x/glossary.json",
                "tool_name": "grep",
                "tool_input": {"pattern": "term"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_t, 0)
        self.assertEqual(out_t, "")
        self.assertEqual(err_t, "")

        # 3. Antigravity read_file (Path) -> allow + pending context queued
        agy_sid = "gsg-agy-1"
        rc_a, out_a, err_a = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-r1",
                    "name": "read_file",
                    "args": {"Path": "/x/registries/glossary.json"},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_a, 0)
        self.assertEqual(err_a, "")
        self.assertEqual(json.loads(out_a), {"decision": "allow"})
        rc_pre, out_pre, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={"conversationId": agy_sid, "workspacePaths": [str(self.repo)], "invocationNum": 1},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_pre, 0)
        self.assertIn("/glossary skill", json.loads(out_pre)["injectSteps"][0]["systemMessage"]["systemMessage"])

        # 4. Cursor Read -> allow + pending context drained on postToolUse
        cur_sid = "gsg-cur-1"
        rc_c, out_c, err_c = _run_dispatch(
            harness="cursor",
            native_event="preToolUse",
            payload={
                "conversation_id": cur_sid,
                "cwd": str(self.repo),
                "tool_name": "Read",
                "tool_input": {"file_path": "/x/registries/glossary.json"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_c, 0)
        self.assertEqual(err_c, "")
        self.assertEqual(json.loads(out_c), {"permission": "allow"})
        rc_cp, out_cp, _ = _run_dispatch(
            harness="cursor",
            native_event="postToolUse",
            payload={
                "conversation_id": cur_sid,
                "cwd": str(self.repo),
                "tool_name": "Read",
                "tool_input": {"file_path": "/x/registries/glossary.json"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cp, 0)
        self.assertIn("/glossary skill", json.loads(out_cp)["additional_context"])


class ShFileFixupTests(unittest.TestCase):
    """Unit & E2E tests for sh_file_fixup (Review Focus #4 Windows/POSIX parity)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.nogit = self.tmp_path / "nogit"
        self.nogit.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "sh-file-fixup",
                    "event": "post_tool_use",
                    "group": "fixup",
                    "capabilities": ["file_write"],
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "mode": "enforce",
                }
            ],
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, cwd: Path | None = None) -> RuntimeContext:
        return build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=cwd or self.nogit,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def test_sh_file_fixup_windows_backslash_and_spaces(self) -> None:
        """Review Focus #4: spaces, escaped backslash path, relative path + cwd, index.lock quoting."""
        script = self.repo / "my script.sh"
        script.write_bytes(b"#!/usr/bin/env bash\r\necho 'hello world'\r\n")
        if os.name != "nt":
            os.chmod(script, 0o644)
        subprocess.run(["git", "add", "my script.sh"], cwd=str(self.repo), check=True)
        subprocess.run(["git", "update-index", "--chmod=-x", "my script.sh"], cwd=str(self.repo), check=True)

        # 1. Invoke via dispatch.py with backslash-separated path (process cwd outside repo)
        win_style_path = str(script).replace("/", "\\")
        rc, out, err = _run_dispatch(
            harness="claude-code",
            native_event="PostToolUse",
            payload={
                "session_id": "fixup-1",
                "cwd": str(self.nogit),
                "hook_event_name": "PostToolUse",
                "tool_name": "Write",
                "tool_input": {"file_path": win_style_path, "content": "x"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(script.read_bytes(), b"#!/usr/bin/env bash\necho 'hello world'\n")
        if os.name != "nt":
            self.assertTrue(bool(script.stat().st_mode & stat.S_IXUSR))
            self.assertIn("fixed: CRLF->LF +x git+x", err)
        else:
            self.assertIn("CRLF->LF", err)
            self.assertIn("git+x", err)
        self.assertEqual(_git_index_mode(self.repo, "my script.sh"), "100755")
        parsed = json.loads(out)
        self.assertEqual(parsed["hookSpecificOutput"]["hookEventName"], "PostToolUse")
        self.assertEqual(parsed["hookSpecificOutput"]["additionalContext"], err.strip())

        # 2. Second run is completely idempotent (no output)
        rc2, out2, err2 = _run_dispatch(
            harness="claude-code",
            native_event="PostToolUse",
            payload={
                "session_id": "fixup-1",
                "cwd": str(self.nogit),
                "hook_event_name": "PostToolUse",
                "tool_name": "Write",
                "tool_input": {"file_path": win_style_path, "content": "x"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc2, 0)
        self.assertEqual(out2, "")
        self.assertEqual(err2, "")

        # 3. Relative tool_input.path with backslash separator resolved against event.cwd (PR #205 parity)
        sub_dir = self.repo / "sub dir"
        sub_dir.mkdir()
        rel_script = sub_dir / "rel script.sh"
        rel_script.write_bytes(b"#!/usr/bin/env bash\r\necho rel\r\n")
        if os.name != "nt":
            os.chmod(rel_script, 0o644)
        subprocess.run(["git", "add", "sub dir/rel script.sh"], cwd=str(self.repo), check=True)
        subprocess.run(["git", "update-index", "--chmod=-x", "sub dir/rel script.sh"], cwd=str(self.repo), check=True)

        rc_rel, out_rel, err_rel = _run_dispatch(
            harness="claude-code",
            native_event="PostToolUse",
            payload={
                "session_id": "fixup-rel",
                "cwd": str(self.repo),
                "hook_event_name": "PostToolUse",
                "tool_name": "search_replace",
                "tool_input": {"path": "sub dir\\rel script.sh", "old_string": "a", "new_string": "b"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_rel, 0)
        self.assertNotIn(b"\r", rel_script.read_bytes())
        self.assertEqual(_git_index_mode(self.repo, "sub dir/rel script.sh"), "100755")
        self.assertIn("rel script.sh", json.loads(out_rel)["hookSpecificOutput"]["additionalContext"])
        self.assertIn("rel script.sh", err_rel)

        # 4. index.lock failure reports fix failed: git+x with safe shell-quoted remediation
        locked_script = self.repo / "it's x.sh"
        locked_script.write_bytes(b"#!/usr/bin/env bash\necho locked\n")
        if os.name != "nt":
            os.chmod(locked_script, 0o755)
        subprocess.run(["git", "add", "it's x.sh"], cwd=str(self.repo), check=True)
        subprocess.run(["git", "update-index", "--chmod=-x", "it's x.sh"], cwd=str(self.repo), check=True)

        lock_file = self.repo / ".git" / "index.lock"
        lock_file.write_text("", encoding="utf-8")
        try:
            rc_lk, out_lk, err_lk = _run_dispatch(
                harness="claude-code",
                native_event="PostToolUse",
                payload={
                    "session_id": "fixup-lock",
                    "cwd": str(self.nogit),
                    "hook_event_name": "PostToolUse",
                    "tool_name": "Edit",
                    "tool_input": {"file_path": str(locked_script)},
                },
                hooks_root=self.hooks_root,
                home_dir=self.home,
            )
        finally:
            if lock_file.exists():
                lock_file.unlink()

        self.assertEqual(rc_lk, 0)
        self.assertIn("fix failed: git+x", err_lk)
        self.assertNotIn("fixed: git+x", err_lk)
        self.assertIn("index.lock", err_lk)
        self.assertIn(f"update-index --chmod=+x -- {shlex.quote(locked_script.name)}", err_lk)
        self.assertEqual(_git_index_mode(self.repo, "it's x.sh"), "100644")
        self.assertEqual(json.loads(out_lk)["hookSpecificOutput"]["additionalContext"], err_lk.strip())

    def test_corrupt_git_index_reports_git_mode_check_and_still_fixes_crlf(self) -> None:
        bad_repo = self.tmp_path / "bad_repo"
        _make_git_repo(bad_repo)
        script = bad_repo / "c.sh"
        script.write_bytes(b"echo c\r\n")
        (bad_repo / ".git" / "index").write_bytes(b"not a valid git index")

        ev = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path=str(script),
            cwd=str(self.nogit),
        )
        verdict = sh_file_fixup.evaluate(ev, self._ctx(), {})
        self.assertEqual(verdict.action, "allow")
        self.assertNotIn(b"\r", script.read_bytes())
        self.assertIn("fix failed: git-mode-check", verdict.context)
        self.assertIn("check the repo with: git -C", verdict.context)
        self.assertNotIn("update-index", verdict.context)

    def test_non_sh_missing_and_path_precedence_noops(self) -> None:
        # Non-.sh file untouched
        txt = self.repo / "note.txt"
        txt.write_bytes(b"hello\r\n")
        ev_txt = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path=str(txt),
        )
        v_txt = sh_file_fixup.evaluate(ev_txt, self._ctx(), {})
        self.assertEqual(v_txt.context, "")
        self.assertEqual(txt.read_bytes(), b"hello\r\n")

        # Missing .sh file silent no-op
        ev_missing = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path=str(self.repo / "does-not-exist.sh"),
        )
        self.assertEqual(sh_file_fixup.evaluate(ev_missing, self._ctx(), {}).context, "")

        # Non-existent Windows drive path silent no-op without crash
        ev_win = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path="C:\\nonexistent\\dir\\script.sh",
        )
        self.assertEqual(sh_file_fixup.evaluate(ev_win, self._ctx(), {}).context, "")

        # transcript_path ending in .sh is ignored; file_path wins over path
        gt = self.repo / "gt.sh"
        gt.write_bytes(b"echo gt\r\n")
        rc_t, out_t, err_t = _run_dispatch(
            harness="claude-code",
            native_event="PostToolUse",
            payload={
                "session_id": "fixup-t",
                "cwd": str(self.nogit),
                "transcript_path": str(gt),
                "tool_name": "search_replace",
                "tool_input": {"old_string": "a", "new_string": "b"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_t, 0)
        self.assertEqual(out_t, "")
        self.assertEqual(err_t, "")
        self.assertIn(b"\r", gt.read_bytes())

        rc_p, out_p, err_p = _run_dispatch(
            harness="claude-code",
            native_event="PostToolUse",
            payload={
                "session_id": "fixup-p",
                "cwd": str(self.nogit),
                "tool_name": "search_replace",
                "tool_input": {"file_path": str(txt), "path": str(gt)},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_p, 0)
        self.assertEqual(out_p, "")
        self.assertEqual(err_p, "")
        self.assertIn(b"\r", gt.read_bytes())

    def test_sh_file_fixup_antigravity_and_cursor_dispatch(self) -> None:
        # Antigravity write_file (Path) -> fixes file, enqueues pending context, returns {}
        agy_sh = self.repo / "agy.sh"
        agy_sh.write_bytes(b"#!/usr/bin/env bash\r\necho agy\r\n")
        agy_sid = "fixup-agy-1"
        rc, out, err = _run_dispatch(
            harness="antigravity",
            native_event="PostToolUse",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-w1",
                    "name": "write_file",
                    "args": {"Path": str(agy_sh)},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(json.loads(out), {})
        self.assertNotIn(b"\r", agy_sh.read_bytes())

        # Cursor Write -> returns additional_context inline on postToolUse
        cur_sh = self.repo / "cur.sh"
        cur_sh.write_bytes(b"#!/usr/bin/env bash\r\necho cur\r\n")
        rc_c, out_c, err_c = _run_dispatch(
            harness="cursor",
            native_event="postToolUse",
            payload={
                "conversation_id": "fixup-cur-1",
                "cwd": str(self.repo),
                "tool_name": "Write",
                "tool_input": {"file_path": str(cur_sh)},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_c, 0)
        self.assertEqual(err_c, "")
        self.assertNotIn(b"\r", cur_sh.read_bytes())
        self.assertIn("sh-file-fixup: cur.sh", json.loads(out_c)["additional_context"])

    def test_sh_file_fixup_symlink_traversal_and_loops(self) -> None:
        """viewsesh#450/#455: symlink before '..' resolves component-wise anchored to event.cwd;
        non-.sh symlink to .sh fixes target; .sh symlink to .txt skips; loop fails closed."""
        sub_dir = self.repo / "sub"
        deep_dir = sub_dir / "deep"
        deep_dir.mkdir(parents=True)

        real_sh = sub_dir / "foo.sh"
        real_sh.write_bytes(b"#!/usr/bin/env bash\r\necho real\r\n")
        decoy_sh = self.repo / "foo.sh"
        decoy_sh.write_bytes(b"#!/usr/bin/env bash\r\necho decoy\r\n")
        if os.name != "nt":
            os.chmod(real_sh, 0o644)
            os.chmod(decoy_sh, 0o644)
        subprocess.run(["git", "add", "sub/foo.sh", "foo.sh"], cwd=str(self.repo), check=True)
        subprocess.run(["git", "update-index", "--chmod=-x", "sub/foo.sh", "foo.sh"], cwd=str(self.repo), check=True)

        link_src = self.repo / "linkSrc"
        try:
            link_src.symlink_to(Path("sub") / "deep", target_is_directory=True)
        except OSError:
            if os.name == "nt":
                self.skipTest("symlinks require privilege on this Windows host")
            raise

        # 1. linkSrc/../foo.sh anchored to event.cwd while process CWD is outside repo
        orig_cwd = os.getcwd()
        try:
            os.chdir(self.nogit)
            ev = CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                capability="file_write",
                native_tool="write_file",
                file_path="linkSrc/../foo.sh",
                cwd=str(self.repo),
            )
            verdict = sh_file_fixup.evaluate(ev, self._ctx(self.nogit), {})
        finally:
            os.chdir(orig_cwd)

        self.assertEqual(verdict.action, "allow")
        self.assertIn("sh-file-fixup: foo.sh", verdict.context)
        self.assertEqual(real_sh.read_bytes(), b"#!/usr/bin/env bash\necho real\n")
        self.assertEqual(_git_index_mode(self.repo, "sub/foo.sh"), "100755")
        # Decoy at repo root MUST remain untouched (proves component-wise walk, not lexical collapse!)
        self.assertEqual(decoy_sh.read_bytes(), b"#!/usr/bin/env bash\r\necho decoy\r\n")
        self.assertEqual(_git_index_mode(self.repo, "foo.sh"), "100644")

        # 2. Non-.sh symlink pointing to a .sh file resolves and fixes the real .sh target
        alias_target = sub_dir / "aliased.sh"
        alias_target.write_bytes(b"#!/usr/bin/env bash\r\necho alias\r\n")
        if os.name != "nt":
            os.chmod(alias_target, 0o644)
        alias_link = self.repo / "run_alias"
        alias_link.symlink_to(Path("sub") / "aliased.sh")
        ev_alias = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path="run_alias",
            cwd=str(self.repo),
        )
        v_alias = sh_file_fixup.evaluate(ev_alias, self._ctx(self.nogit), {})
        self.assertIn("aliased.sh", v_alias.context)
        self.assertEqual(alias_target.read_bytes(), b"#!/usr/bin/env bash\necho alias\n")

        # 3. .sh symlink pointing to a non-.sh file MUST NOT touch the .txt target
        notes = self.repo / "notes.txt"
        notes.write_bytes(b"keep crlf\r\n")
        fake_sh = self.repo / "fake.sh"
        fake_sh.symlink_to(notes)
        ev_fake = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path=str(fake_sh),
            cwd=str(self.repo),
        )
        v_fake = sh_file_fixup.evaluate(ev_fake, self._ctx(self.nogit), {})
        self.assertEqual(v_fake.context, "")
        self.assertEqual(notes.read_bytes(), b"keep crlf\r\n")

        # 4. Symlink loop fails closed cleanly (silent allow, no crash)
        loop_sh = self.repo / "loop.sh"
        loop_sh.symlink_to(Path("loop.sh"))
        ev_loop = CanonicalEvent(
            harness="claude-code",
            event="post_tool_use",
            capability="file_write",
            native_tool="Write",
            file_path=str(loop_sh),
            cwd=str(self.repo),
        )
        v_loop = sh_file_fixup.evaluate(ev_loop, self._ctx(self.nogit), {})
        self.assertEqual(v_loop.action, "allow")
        self.assertEqual(v_loop.context, "")

    def test_sh_file_fixup_codex_multi_file_apply_patch_and_symlink_safety(self) -> None:
        """Me7bd-004 #455: single Codex apply_patch fixes 2+ .sh files, resolves symlinks
        anchored to event.cwd (linkSrc/../target.sh), deduplicates targets, and fails
        safely on loops, dangling links, and >40-hop chains without aborting siblings."""
        scripts_dir = self.repo / "scripts"
        scripts_dir.mkdir()
        first_sh = scripts_dir / "first.sh"
        second_sh = scripts_dir / "second.sh"
        readme_md = self.repo / "README.md"
        first_sh.write_bytes(b"#!/usr/bin/env bash\r\necho first\r\n")
        second_sh.write_bytes(b"#!/usr/bin/env bash\r\necho second\r\n")
        readme_md.write_bytes(b"hello\r\n")

        sub_dir = self.repo / "sub"
        deep_dir = sub_dir / "deep"
        deep_dir.mkdir(parents=True)
        real_target_sh = sub_dir / "target.sh"
        decoy_target_sh = self.repo / "target.sh"
        real_target_sh.write_bytes(b"#!/usr/bin/env bash\r\necho real-target\r\n")
        decoy_target_sh.write_bytes(b"#!/usr/bin/env bash\r\necho decoy-target\r\n")

        if os.name != "nt":
            for p in (first_sh, second_sh, real_target_sh, decoy_target_sh):
                os.chmod(p, 0o644)
        subprocess.run(
            ["git", "add", "scripts/first.sh", "scripts/second.sh", "sub/target.sh", "target.sh"],
            cwd=str(self.repo),
            check=True,
        )
        subprocess.run(
            ["git", "update-index", "--chmod=-x", "scripts/first.sh", "scripts/second.sh", "sub/target.sh", "target.sh"],
            cwd=str(self.repo),
            check=True,
        )

        # Symlink setup (skip symlink-specific entries only if Windows denies symlink creation)
        symlinks_available = True
        chain_real_sh = self.repo / "chain_real.sh"
        chain_real_sh.write_bytes(b"#!/usr/bin/env bash\r\necho deep-chain\r\n")
        if os.name != "nt":
            os.chmod(chain_real_sh, 0o644)
        try:
            (self.repo / "linkSrc").symlink_to(Path("sub") / "deep", target_is_directory=True)
            (self.repo / "loop.sh").symlink_to(Path("loop.sh"))
            (self.repo / "dangling.sh").symlink_to(Path("no-such-file.sh"))
            # > 40 hop symlink chain: hop_00.sh -> hop_01.sh -> ... -> hop_41.sh -> chain_real.sh
            prev = Path("chain_real.sh")
            for idx in range(41, -1, -1):
                hop = self.repo / f"hop_{idx:02d}.sh"
                hop.symlink_to(prev)
                prev = Path(hop.name)
        except OSError:
            if os.name == "nt":
                symlinks_available = False
            else:
                raise

        patch_lines = [
            "*** Begin Patch",
            "*** Update File: README.md",
            "@@",
            "+doc",
            "*** Update File: scripts/first.sh",
            "@@",
            "+echo first",
            "*** Add File: scripts/second.sh",
            "+#!/usr/bin/env bash",
        ]
        if symlinks_available:
            patch_lines.extend(
                [
                    "*** Update File: linkSrc/../target.sh",
                    "@@",
                    "+echo real-target",
                    "*** Update File: sub/target.sh",
                    "@@",
                    "+echo dup-same-target",
                    "*** Update File: loop.sh",
                    "@@",
                    "+x",
                    "*** Update File: dangling.sh",
                    "@@",
                    "+x",
                    "*** Update File: hop_00.sh",
                    "@@",
                    "+x",
                ]
            )
        patch_lines.append("*** End Patch")
        patch_cmd = "\n".join(patch_lines) + "\n"

        orig_cwd = os.getcwd()
        try:
            os.chdir(self.nogit)
            rc, out, err = _run_dispatch(
                harness="codex",
                native_event="PostToolUse",
                payload={
                    "session_id": "cx-multi-fixup",
                    "cwd": str(self.repo),
                    "tool_name": "apply_patch",
                    "tool_input": {"command": patch_cmd},
                },
                hooks_root=self.hooks_root,
                home_dir=self.home,
            )
        finally:
            os.chdir(orig_cwd)

        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed = json.loads(out)
        self.assertEqual(parsed["hookSpecificOutput"]["hookEventName"], "PostToolUse")
        ctx_text = parsed["hookSpecificOutput"]["additionalContext"]

        # Both scripts/first.sh and scripts/second.sh fixed
        self.assertEqual(first_sh.read_bytes(), b"#!/usr/bin/env bash\necho first\n")
        self.assertEqual(second_sh.read_bytes(), b"#!/usr/bin/env bash\necho second\n")
        self.assertEqual(_git_index_mode(self.repo, "scripts/first.sh"), "100755")
        self.assertEqual(_git_index_mode(self.repo, "scripts/second.sh"), "100755")
        self.assertIn("sh-file-fixup: first.sh", ctx_text)
        self.assertIn("sh-file-fixup: second.sh", ctx_text)
        # Non-.sh untouched
        self.assertEqual(readme_md.read_bytes(), b"hello\r\n")

        if symlinks_available:
            # linkSrc/../target.sh resolved component-wise to sub/target.sh; decoy untouched
            self.assertEqual(real_target_sh.read_bytes(), b"#!/usr/bin/env bash\necho real-target\n")
            self.assertEqual(_git_index_mode(self.repo, "sub/target.sh"), "100755")
            self.assertEqual(decoy_target_sh.read_bytes(), b"#!/usr/bin/env bash\r\necho decoy-target\r\n")
            self.assertEqual(_git_index_mode(self.repo, "target.sh"), "100644")
            # Deduplicated: target.sh reported only once despite linkSrc/../target.sh + sub/target.sh
            self.assertEqual(ctx_text.count("sh-file-fixup: target.sh"), 1)
            # >40-hop chain failed closed cleanly -> chain_real.sh untouched
            self.assertEqual(chain_real_sh.read_bytes(), b"#!/usr/bin/env bash\r\necho deep-chain\r\n")

        # Second identical run is completely silent (idempotent)
        rc2, out2, err2 = _run_dispatch(
            harness="codex",
            native_event="PostToolUse",
            payload={
                "session_id": "cx-multi-fixup",
                "cwd": str(self.repo),
                "tool_name": "apply_patch",
                "tool_input": {"command": patch_cmd},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual((rc2, out2, err2), (0, "", ""))


_DDG_ELEMENT_SENTENCES: dict[str, str] = {
    "identity": "You are M3e28-001-Alpha, a delegate (level 1).",
    "rules": "Read every CLAUDE.md and rule file in full.",
    "skills": "Load /delegate first.",
    "OL": "Operational learning: hooks must be smoke-tested.",
    "transcripts": "Parent transcript: /tmp/parent-session.jsonl",
    "conflict": "Conflict priority (D-DEL6): commander first.",
    "WRITE_BLOCKED": "On a denial output WRITE_BLOCKED.",
    "md-prefix": "D-DEL1: prefix every markdown file with your name.",
    "brief": "Before any other work, read your mission brief (D-DEL10).",
    "scratch": "Follow /scratch for temporary files.",
}


def _ddg_prompt_without(omit: str | None = None) -> str:
    return " ".join(
        sentence for name, sentence in _DDG_ELEMENT_SENTENCES.items() if name != omit
    )


class DelegationScorerTests(unittest.TestCase):
    """Unit tests for ait_hooks.lib.delegation_scorer (10-element /delegate v3.8 + #269/#270/#271)."""

    def test_full_ten_elements_and_each_single_missing_element(self) -> None:
        expected_elements = (
            "identity",
            "rules",
            "skills",
            "OL",
            "transcripts",
            "conflict",
            "WRITE_BLOCKED",
            "md-prefix",
            "brief",
            "scratch",
        )
        self.assertEqual(ALL_ELEMENTS, expected_elements)
        self.assertEqual(DUTY_TOTAL, 10)
        self.assertNotIn("access", ALL_ELEMENTS)

        full = score_delegation_prompt(_ddg_prompt_without(None))
        self.assertIsInstance(full, DelegationScore)
        self.assertEqual(full.score, 10)
        self.assertEqual(full.total, 10)
        self.assertEqual(full.missing, [])
        self.assertEqual(full.guidance, "")
        self.assertEqual(full.advisories, [])

        for elem in ALL_ELEMENTS:
            with self.subTest(missing=elem):
                res = score_delegation_prompt(_ddg_prompt_without(elem))
                self.assertEqual(res.score, 9)
                self.assertEqual(res.total, 10)
                self.assertEqual(res.missing, [elem])
                self.assertTrue(len(res.guidance) > 0)

        bare = score_delegation_prompt("Do the thing.")
        self.assertEqual(bare.score, 0)
        self.assertEqual(bare.total, 10)
        self.assertEqual(bare.missing, list(ALL_ELEMENTS))

    def test_zero_hardcoded_file_paths_in_reminder_and_guidance(self) -> None:
        """#271: REMINDER and every ELEMENT_GUIDANCE entry contain zero hardcoded file paths."""
        forbidden_tokens = ("~/.claude", ".claude/", "CLAUDE.md", "<repo>/", "/Users/", "C:\\")
        for tok in forbidden_tokens:
            self.assertNotIn(tok, delegation_duty_guard.REMINDER)
        self.assertIn("/delegate", delegation_duty_guard.REMINDER)
        self.assertIn("recursively", delegation_duty_guard.REMINDER.lower())

        self.assertEqual(set(ELEMENT_GUIDANCE.keys()), set(ALL_ELEMENTS))
        for elem, text in ELEMENT_GUIDANCE.items():
            with self.subTest(element=elem):
                self.assertTrue(text.strip())
                for tok in forbidden_tokens:
                    self.assertNotIn(tok, text)

    def test_lenient_and_strict_matching_parity_and_rc_ids(self) -> None:
        # Rules: legacy requires BOTH CLAUDE.md and rule(s)
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("rules") + " Read the CLAUDE.md files.").missing,
            ["rules"],
        )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("rules") + " Read every .claude/rules file.").missing,
            ["rules"],
        )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("rules") + " Read CLAUDE.md and the\nrules in full.").score,
            10,
        )

        # #270: Rules accepts brief RC-IDs WITHOUT CLAUDE.md duplication
        for rc_phrase in (
            "Always-on: /delegate, scoped rules. Execute brief required-context 3e28-RC001 through 3e28-RC008.",
            "Execute required-context list RC001 in mission brief.",
            "Load scoped rules from 03af-RC001 in M03af-001-audit-brief.md.",
        ):
            with self.subTest(rc_accept=rc_phrase):
                res = score_delegation_prompt(_ddg_prompt_without("rules") + " " + rc_phrase)
                self.assertEqual(res.score, 10)
                self.assertEqual(res.missing, [])

        # RC-ID negative controls: missing required-context/scoped rules/Always-on OR missing brief ref
        base_no_rules_no_brief = " ".join(
            s for k, s in _DDG_ELEMENT_SENTENCES.items() if k not in ("rules", "brief")
        )
        self.assertIn(
            "rules",
            score_delegation_prompt(base_no_rules_no_brief + " See 3e28-RC001 required-context.").missing,
        )
        self.assertIn(
            "rules",
            score_delegation_prompt(_ddg_prompt_without("rules") + " Reference 3e28-RC001.").missing,
        )

        # Skills accepts 'delegate skill' and 'skills/delegate' but not bare 'skills'
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("skills") + " Load the delegate skill, then scratch.").score,
            10,
        )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("skills") + " Load the skills you need.").missing,
            ["skills"],
        )

        # Transcripts accepts all harness forms and rejects generic 'conversation history'
        for tr_phrase in (
            "Ancestor transcripts: list below.",
            "Chain-of-command transcript attached.",
            "Session transcript available.",
            "Transcript: /tmp/a.jsonl",
            "Inspect transcript_full.jsonl via jq.",
            "Use read-session-full.py to filter.",
            "Path: agent-transcripts/abc/abc.jsonl",
            "~/.claude/projects/repo/abc.jsonl",
            "~/.gemini/antigravity/brain/uuid/transcript.jsonl",
        ):
            with self.subTest(transcripts_ok=tr_phrase):
                self.assertEqual(
                    score_delegation_prompt(_ddg_prompt_without("transcripts") + " " + tr_phrase).score,
                    10,
                )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("transcripts") + " Check conversation history.").missing,
            ["transcripts"],
        )

        # Brief accepts mission brief, <name>-brief.md, D-DEL10; rejects bare 'brief summary'
        for br_phrase in (
            "Read your mission brief first.",
            "File: M03af-001-task-brief.md",
            "Follow D-DEL10 before work.",
        ):
            with self.subTest(brief_ok=br_phrase):
                self.assertEqual(
                    score_delegation_prompt(_ddg_prompt_without("brief") + " " + br_phrase).score,
                    10,
                )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("brief") + " Give a brief summary under d-del10.").missing,
            ["brief"],
        )

        # Scratch accepts /scratch, .scratch/, .scratch\, scratch dir/directory/folder/path, scratch:
        for sc_phrase in (
            "Use /scratch for logs.",
            "Write under .scratch/session-1/",
            "Write under .scratch\\session-1\\",
            "Create scratch directory first.",
            "Use the scratch folder.",
            "Scratch: /tmp/work",
        ):
            with self.subTest(scratch_ok=sc_phrase):
                self.assertEqual(
                    score_delegation_prompt(_ddg_prompt_without("scratch") + " " + sc_phrase).score,
                    10,
                )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("scratch") + " Start from scratch on this.").missing,
            ["scratch"],
        )

        # md-prefix accepts wrapped 'Name every .md file ... prefix' but rejects bare 'date prefix'
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("md-prefix") + " Name every .md file you write with the prefix S2-Audit-.").score,
            10,
        )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("md-prefix") + " Use a date prefix for log.md files.").missing,
            ["md-prefix"],
        )

        # Identity rejects lowercase 's3'; accepts 'S3'
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("identity") + " Fix the s3 bucket config.").missing,
            ["identity"],
        )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("identity") + " Mission S3-Audit.").score,
            10,
        )

        # Conflict accepts 'CONFLICT:' and rejects 'merge conflict resolution'
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("conflict") + " Do the merge conflict resolution in git.").missing,
            ["conflict"],
        )
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without("conflict") + " Report each CONFLICT: line.").score,
            10,
        )

    def test_skill_overrides_contradiction_positive_and_negative_controls(self) -> None:
        """#269: Flag Skill overrides: none. + pr-ship/shipping.md + PAUSE/NEVER merge; suppress read-only audits."""
        base = _ddg_prompt_without(None)

        # Positive controls: operational shipping + hold with 'Skill overrides: none.'
        for extra in (
            "\nSkill overrides: none.\nObjectives: Follow references/shipping.md and PAUSE before merging.",
            "\nSkill overrides: none.\nRequired context: `shipping.md`.\nConstraints: NEVER merge the PR.",
            "\nSkill overrides: none\nUse pr-ship to open PR; do not merge automatically.",
            "\nSkill overrides: none.\nFollow shipping.md (no-merge mode).",
        ):
            with self.subTest(positive=extra):
                res = score_delegation_prompt(base + extra)
                self.assertEqual(res.score, 10)
                self.assertTrue(
                    any("skill overrides" in adv.lower() for adv in res.advisories),
                    f"Expected Skill overrides advisory, got {res.advisories!r}",
                )

        # Negative controls: read-only audits, quoted/backticked audit descriptions, explicit overrides
        for extra in (
            "\nRead-only audit of #269.\nSkill overrides: none.\nCheck pr-ship / shipping.md with PAUSE / NEVER merge.",
            "\nNEVER modify any tracked file.\nSkill overrides: none.\nReview shipping.md and NEVER merge behavior.",
            "\nOut of scope: repo edits or commits.\nSkill overrides: none.\nInspect pr-ship and PAUSE directives.",
            "\nSkill overrides: none.\nObjective: Flag `Skill overrides: none.` when `pr-ship`/`shipping.md` co-occurs with `PAUSE`/`NEVER merge`.",
            '\nSkill overrides: none.\nBackground: Issue #269 mentions "pr-ship / shipping.md with PAUSE / NEVER merge".',
            "\nSkill overrides: shipping.md — open PR only, PAUSE and NEVER merge.",
            "\nSkill overrides: none.\nFollow shipping.md to ship and merge the PR.",
            "\nSkill overrides: none.\nRun tests and PAUSE before continuing.",
            "\nSkill overrides: none.\n```\npr-ship shipping.md PAUSE NEVER merge\n```",
        ):
            with self.subTest(negative=extra):
                res = score_delegation_prompt(base + extra)
                self.assertFalse(
                    any("skill overrides" in adv.lower() for adv in res.advisories),
                    f"Unexpected Skill overrides advisory for negative control: {res.advisories!r}",
                )

    def test_level_ge_2_ancestor_transcript_verification(self) -> None:
        """#269: level >= 2 requires >= level distinct normalized ancestor transcript paths."""
        base_no_id_tr = " ".join(
            s for k, s in _DDG_ELEMENT_SENTENCES.items() if k not in ("identity", "transcripts")
        )

        # Level 1 with 1 transcript -> clean
        p_l1 = (
            "You are M1-Task, delegated by L0 (level 1). "
            "Parent transcript: ~/.gemini/antigravity/brain/aaaa1111/.system_generated/logs/transcript.jsonl "
            + base_no_id_tr
        )
        self.assertEqual(score_delegation_prompt(p_l1).advisories, [])

        # Level 2 with only 1 transcript -> advisory
        p_l2_one = (
            "You are M2-Task, delegated by M1 (level 2). "
            "Parent transcript: /Users/jose/.gemini/antigravity/brain/aaaa1111/.system_generated/logs/transcript.jsonl "
            + base_no_id_tr
        )
        r_l2_one = score_delegation_prompt(p_l2_one)
        self.assertEqual(r_l2_one.score, 10)
        self.assertTrue(any("level 2" in a.lower() and "1" in a for a in r_l2_one.advisories), r_l2_one.advisories)

        # Level 2 with 2 duplicate paths (~ vs /Users/jose, and transcript.jsonl vs transcript_full.jsonl) -> counts as 1 -> advisory
        p_l2_dup_home = (
            "## Your identity\n- name: M2-Task\n- level: 2\n"
            "Ancestor transcripts:\n"
            "- ~/.gemini/antigravity/brain/aaaa1111/.system_generated/logs/transcript.jsonl\n"
            "- /Users/jose/.gemini/antigravity/brain/aaaa1111/.system_generated/logs/transcript_full.jsonl\n"
            + base_no_id_tr
        )
        r_l2_dup = score_delegation_prompt(p_l2_dup_home)
        self.assertTrue(any("level 2" in a.lower() and "1" in a for a in r_l2_dup.advisories), r_l2_dup.advisories)

        # Windows backslash vs POSIX slash for same Claude transcript -> counts as 1 -> advisory
        p_l2_win_dup = (
            "You are M2-Win, delegated by M1 (level 2).\n"
            "Parent transcript: C:\\Users\\jose\\.claude\\projects\\p\\sess0.jsonl\n"
            "Ancestor transcript: ~/.claude/projects/p/sess0.jsonl\n"
            + base_no_id_tr
        )
        r_l2_win = score_delegation_prompt(p_l2_win_dup)
        self.assertTrue(any("level 2" in a.lower() and "1" in a for a in r_l2_win.advisories), r_l2_win.advisories)

        # Level 2 with 2 distinct ancestor transcripts -> clean
        p_l2_ok = (
            "You are M2-Task, delegated by M1 (level 2).\n"
            "Ancestor transcripts:\n"
            "- /Users/jose/.gemini/antigravity/brain/aaaa1111/.system_generated/logs/transcript.jsonl\n"
            "- /Users/jose/.gemini/antigravity/brain/bbbb2222/.system_generated/logs/transcript.jsonl\n"
            + base_no_id_tr
        )
        self.assertEqual(score_delegation_prompt(p_l2_ok).advisories, [])

        # Level 3 with 2 distinct -> advisory; with 3 distinct -> clean
        p_l3_two = p_l2_ok.replace("(level 2)", "(level 3)")
        self.assertTrue(any("level 3" in a.lower() for a in score_delegation_prompt(p_l3_two).advisories))
        p_l3_three = p_l3_two + "\n- /Users/jose/.gemini/antigravity/brain/cccc3333/.system_generated/logs/transcript.jsonl"
        self.assertEqual(score_delegation_prompt(p_l3_three).advisories, [])

        # Prose 'level 2' far away from identity header MUST NOT trigger false level extraction
        p_prose = _ddg_prompt_without(None) + (" " * 400) + "Note: investigate (level 2) cache behavior."
        self.assertEqual(score_delegation_prompt(p_prose).advisories, [])

    def test_foreign_cursor_agents_prompt_advisory_negation_aware(self) -> None:
        """#270: Negation-aware foreign .cursor/AGENTS.md check on non-Cursor harnesses."""
        base = _ddg_prompt_without(None)

        # Positive on non-Cursor harnesses
        for harness in ("antigravity", "claude-code", "codex", "gemini-cli"):
            with self.subTest(harness=harness):
                r_posix = score_delegation_prompt(base + " Load ~/.cursor/AGENTS.md in full.", harness=harness)
                self.assertTrue(any(".cursor/AGENTS.md" in a for a in r_posix.advisories), r_posix.advisories)
                r_win = score_delegation_prompt(
                    base + " Load %USERPROFILE%\\.cursor\\AGENTS.md.", harness=harness
                )
                self.assertTrue(any(".cursor/AGENTS.md" in a for a in r_win.advisories), r_win.advisories)

        # Allowed on cursor and grok-tui
        for harness in ("cursor", "grok-tui"):
            with self.subTest(cursor_harness=harness):
                res = score_delegation_prompt(base + " Load ~/.cursor/AGENTS.md in full.", harness=harness)
                self.assertEqual(res.advisories, [])

        # Suppressed when negated within preceding clause
        for negated in (
            "do NOT load ~/.cursor/AGENTS.md",
            "never read ~/.cursor/AGENTS.md on Antigravity",
            "excluding .cursor/AGENTS.md",
            "skip ~/.cursor/AGENTS.md",
            "omit .cursor/AGENTS.md",
            "without ~/.cursor/AGENTS.md",
            "not ~/.cursor/AGENTS.md",
        ):
            with self.subTest(negated=negated):
                res = score_delegation_prompt(base + " " + negated, harness="antigravity")
                self.assertEqual(res.advisories, [], f"Negation failed for {negated!r}: {res.advisories!r}")

        # Negation in a prior sentence MUST NOT suppress an unnegated load in the next sentence
        res_next_sent = score_delegation_prompt(
            base + " Do not retry.\nLoad ~/.cursor/AGENTS.md in full.",
            harness="antigravity",
        )
        self.assertTrue(any(".cursor/AGENTS.md" in a for a in res_next_sent.advisories))

    def test_max_chars_truncation_cap_and_adversarial_performance(self) -> None:
        # Element placed past max_chars must not be matched
        prompt = _ddg_prompt_without("WRITE_BLOCKED") + (" " * 50) + "WRITE_BLOCKED"
        res_capped = score_delegation_prompt(prompt, max_chars=len(_ddg_prompt_without("WRITE_BLOCKED")) + 10)
        self.assertEqual(res_capped.missing, ["WRITE_BLOCKED"])
        res_full = score_delegation_prompt(prompt)
        self.assertEqual(res_full.score, 10)

        # Adversarial 300 KB 'name prefix ' repeats must stay well under 500ms
        import time

        adv = "name prefix " * 25000
        t0 = time.monotonic()
        res_adv = score_delegation_prompt(adv)
        elapsed_ms = (time.monotonic() - t0) * 1000.0
        self.assertEqual(res_adv.score, 0)
        self.assertLess(elapsed_ms, 500.0)

    def test_remediation_non_transcript_jsonl_long_negation_and_scoped_read_only(self) -> None:
        """Important #7, Minor #4, Minor #5: non-transcript jsonl, 140-char negation, scoped read-only."""
        base_no_id_tr = " ".join(
            s for k, s in _DDG_ELEMENT_SENTENCES.items() if k not in ("identity", "transcripts")
        )

        # Important #7: non-transcript .jsonl files must NOT mask a missing grandparent transcript
        for decoy in (
            "/Users/jose/repos/aitools/.scratch/session-1/events.jsonl",
            "/Users/jose/repos/aitools/.scratch/session-1/.pending-context.jsonl",
            "/Users/jose/repos/aitools/.scratch/session-1/.pending-context.drain.42.jsonl",
            "/Users/jose/.aitools/logs/checks.jsonl",
            "/Users/jose/.aitools/logs/deploy.jsonl",
            "/tmp/metrics/custom-output.jsonl",
        ):
            with self.subTest(decoy_jsonl=decoy):
                p_decoy = (
                    "You are M2-Worker (level 2). "
                    "Parent transcript: /Users/jose/.gemini/antigravity/brain/aaaa1111/.system_generated/logs/transcript.jsonl. "
                    f"Log file: {decoy}. "
                    + base_no_id_tr
                )
                r_decoy = score_delegation_prompt(p_decoy, harness="antigravity")
                self.assertEqual(r_decoy.score, 10)
                self.assertTrue(
                    any("level 2" in a.lower() and "1" in a for a in r_decoy.advisories),
                    f"Decoy {decoy} masked missing grandparent transcript: {r_decoy.advisories!r}",
                )

        # Valid transcript conventions across harnesses still count cleanly
        p_valid_two = (
            "You are M2-Worker (level 2).\n"
            "- /Users/jose/.claude/projects/aitools/parent-1.jsonl\n"
            "- /Users/jose/.grok/agent-host/grandparent-0.jsonl\n"
            + base_no_id_tr
        )
        self.assertEqual(score_delegation_prompt(p_valid_two, harness="claude-code").advisories, [])

        # Minor #4: multi-item negation list > 55 chars (<= 140 chars) within same clause
        long_neg = (
            "Do not read ~/.claude/CLAUDE.md, ~/.gemini/GEMINI.md, "
            "~/.gemini/config/AGENTS.md, or ~/.cursor/AGENTS.md."
        )
        self.assertFalse(has_unnegated_foreign_cursor_agents(long_neg))
        self.assertEqual(
            score_delegation_prompt(_ddg_prompt_without(None) + " " + long_neg, harness="antigravity").advisories,
            [],
        )
        # Still flags when separated by a clause boundary
        self.assertTrue(
            has_unnegated_foreign_cursor_agents(
                "Do not read ~/.claude/CLAUDE.md, ~/.gemini/GEMINI.md. Load ~/.cursor/AGENTS.md."
            )
        )

        # Minor #5: shipping prompt mentioning delegating a read-only review STILL fires contradiction
        base = _ddg_prompt_without(None)
        for shipping_with_review in (
            "\nSkill overrides: none.\n"
            "Objectives: Follow shipping.md, run an independent read-only review, and PAUSE — NEVER merge.",
            "\nSkill overrides: none.\n"
            "Follow pr-ship and launch a fresh read-only audit subagent; do not merge automatically.",
        ):
            with self.subTest(shipping_with_review=shipping_with_review):
                res_ship = score_delegation_prompt(base + shipping_with_review)
                self.assertTrue(
                    any("skill overrides" in a.lower() for a in res_ship.advisories),
                    f"Delegated read-only review suppressed shipping contradiction: {res_ship.advisories!r}",
                )

        # Genuine mission-level read-only review stays suppressed
        genuine_ro = (
            base
            + "\nRole: read-only review of PR #277.\n"
            + "Skill overrides: none.\n"
            + "Check shipping.md and NEVER merge behavior."
        )
        self.assertFalse(
            any("skill overrides" in a.lower() for a in score_delegation_prompt(genuine_ro).advisories)
        )


class DelegationDutyGuardTests(unittest.TestCase):
    """Unit & E2E tests for delegation_duty_guard (#269/#270/#271) across all harnesses."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _write_ddg_manifest(
        self,
        mode: str | dict[str, str] = "observe",
        config: dict[str, Any] | None = None,
    ) -> None:
        entry: dict[str, Any] = {
            "id": "delegation-duty-guard",
            "event": ["pre_tool_use", "subagent_start"],
            "group": "guards",
            "capabilities": ["subagent"],
            "harnesses": ["*"],
            "runner": "python",
            "module": "ait_hooks.hooks.delegation_duty_guard",
            "mode": mode,
        }
        if config:
            entry["config"] = config
        _write_manifest(self.hooks_root, [entry])

    def test_claude_agent_task_and_grok_spawn_subagent_quiet_on_pass_and_gap(self) -> None:
        self._write_ddg_manifest("observe")
        full_prompt = _ddg_prompt_without(None)

        # #271: Claude Agent & Task 10/10 with 0 advisories -> SILENT (exit 0, empty stdout & stderr), telemetry emitted
        for tool in ("Agent", "Task"):
            with self.subTest(tool=tool):
                sid = f"ddg-cc-pass-{tool.lower()}"
                rc, out, err = _run_dispatch(
                    harness="claude-code",
                    native_event="PreToolUse",
                    payload={
                        "session_id": sid,
                        "transcript_path": "/Users/x/.claude/projects/p/s.jsonl",
                        "cwd": str(self.repo),
                        "hook_event_name": "PreToolUse",
                        "tool_name": tool,
                        "tool_input": {"description": "t", "prompt": full_prompt, "subagent_type": "general-purpose"},
                    },
                    hooks_root=self.hooks_root,
                    home_dir=self.home,
                )
                self.assertEqual((rc, out, err), (0, "", ""))
                ev_file = self.repo / ".scratch" / f"session-{sid}" / "events.jsonl"
                recs = [json.loads(line) for line in ev_file.read_text(encoding="utf-8").splitlines() if line.strip()]
                self.assertTrue(
                    any(
                        r.get("type") == "delegation"
                        and r.get("src") == "ddg"
                        and r.get("d") == {
                            "score": 10,
                            "total": 10,
                            "missing": "",
                            "mode": "observe",
                            "tool": tool,
                            "checked": 1,
                        }
                        for r in recs
                    ),
                    f"expected passing telemetry for {tool}: {recs}",
                )

        # Real-shape payload transcript_path in outer JSON must NOT count as transcripts in prompt
        rc_gap, out_gap, err_gap = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "ddg-cc-gap",
                "transcript_path": "/Users/x/.claude/projects/p/s.jsonl",
                "cwd": str(self.repo),
                "hook_event_name": "PreToolUse",
                "tool_name": "Agent",
                "tool_input": {"description": "t", "prompt": _ddg_prompt_without("transcripts")},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_gap, 0)
        self.assertIn("[delegation-guard] Agent: 9/10 duty elements. Missing: transcripts.", err_gap)
        self.assertNotIn(delegation_duty_guard.REMINDER, err_gap)
        self.assertIn("See the /delegate skill.", err_gap)
        self.assertEqual(json.loads(out_gap)["hookSpecificOutput"]["additionalContext"], err_gap.strip())

        # Grok Build spawn_subagent (camelCase + snake_case compat payload) + telemetry tool name
        rc_grok, out_grok, err_grok = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "sessionId": "ddg-grok-1",
                "session_id": "ddg-grok-1",
                "transcriptPath": "/Users/x/.grok/agent-host/t.jsonl",
                "cwd": str(self.repo),
                "hookEventName": "pre_tool_use",
                "hook_event_name": "PreToolUse",
                "toolName": "spawn_subagent",
                "tool_name": "spawn_subagent",
                "toolInput": {"description": "t", "prompt": _ddg_prompt_without("OL"), "background": False},
                "tool_input": {"description": "t", "prompt": _ddg_prompt_without("OL"), "background": False},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_grok, 0)
        self.assertIn("[delegation-guard] spawn_subagent: 9/10 duty elements. Missing: OL.", err_grok)
        self.assertIn("See the /delegate skill.", json.loads(out_grok)["hookSpecificOutput"]["additionalContext"])

        ev_file = self.repo / ".scratch" / "session-ddg-grok-1" / "events.jsonl"
        ev_recs = [json.loads(line) for line in ev_file.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertTrue(
            any(
                r.get("type") == "delegation"
                and r.get("src") == "ddg"
                and r.get("d") == {
                    "score": 9,
                    "total": 10,
                    "missing": "OL",
                    "mode": "observe",
                    "tool": "spawn_subagent",
                    "checked": 1,
                }
                for r in ev_recs
            ),
            f"unexpected telemetry records: {ev_recs}",
        )

        # Agent without prompt: zero-path REMINDER + checked: 0
        rc_np, out_np, err_np = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "ddg-cc-noprompt",
                "cwd": str(self.repo),
                "hook_event_name": "PreToolUse",
                "tool_name": "Agent",
                "tool_input": {"description": "You are S3-X", "subagent_type": "general-purpose"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_np, 0)
        self.assertIn(delegation_duty_guard.REMINDER, err_np)
        self.assertIn("no prompt in the input; duty elements not checked.", err_np)
        np_ev = self.repo / ".scratch" / "session-ddg-cc-noprompt" / "events.jsonl"
        np_rec = json.loads(np_ev.read_text(encoding="utf-8").splitlines()[0])
        self.assertEqual(np_rec["d"]["checked"], 0)
        self.assertEqual(np_rec["d"]["total"], 10)
        self.assertEqual(np_rec["d"]["tool"], "Agent")

        # Non-subagent tools (Bash, Workflow, Execute) are silent
        for other_tool in ("Bash", "Workflow", "Execute"):
            rc_o, out_o, err_o = _run_dispatch(
                harness="claude-code",
                native_event="PreToolUse",
                payload={
                    "session_id": "ddg-cc-other",
                    "cwd": str(self.repo),
                    "tool_name": other_tool,
                    "tool_input": {"command": "ls", "code": "host.agent(1)"},
                },
                hooks_root=self.hooks_root,
                home_dir=self.home,
            )
            self.assertEqual((rc_o, out_o, err_o), (0, "", ""))

    def test_antigravity_cursor_codex_quiet_on_pass_and_enforce_mode(self) -> None:
        self._write_ddg_manifest({"claude-code": "enforce", "antigravity": "observe", "cursor": "observe"})

        # 1. Claude enforce mode: gap -> exit 2 + stderr, 10/10 -> exit 0 SILENT
        rc_enf, out_enf, err_enf = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "ddg-enf-1",
                "cwd": str(self.repo),
                "tool_name": "Agent",
                "tool_input": {"prompt": _ddg_prompt_without("conflict")},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_enf, 2)
        self.assertEqual(out_enf, "")
        self.assertIn("Missing: conflict.", err_enf)

        rc_ok, out_ok, err_ok = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "ddg-enf-2",
                "cwd": str(self.repo),
                "tool_name": "Agent",
                "tool_input": {"prompt": _ddg_prompt_without(None)},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual((rc_ok, out_ok, err_ok), (0, "", ""))

        # 2. Antigravity invoke_subagent: passing 10/10 queues NOTHING into .pending-context.jsonl!
        sid_pass = "ddg-agy-pass"
        rc_ap, out_ap, err_ap = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload={
                "conversationId": sid_pass,
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-pass",
                    "name": "invoke_subagent",
                    "args": {"TypeName": "self", "Role": "Worker", "Prompt": _ddg_prompt_without(None)},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_ap, 0)
        self.assertEqual(err_ap, "")
        self.assertEqual(json.loads(out_ap), {"decision": "allow"})
        rc_pre_pass, out_pre_pass, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={"conversationId": sid_pass, "workspacePaths": [str(self.repo)], "invocationNum": 1},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_pre_pass, 0)
        self.assertEqual(json.loads(out_pre_pass), {})

        # Antigravity invoke_subagent gap: BOTH flat Prompt and Subagents[] enqueue targeted reminder
        for variant, args_obj in (
            ("flat", {"TypeName": "self", "Role": "Worker", "Prompt": _ddg_prompt_without("md-prefix")}),
            ("list", {"Subagents": [{"TypeName": "self", "Role": "Worker", "Prompt": _ddg_prompt_without("md-prefix")}]}),
        ):
            with self.subTest(antigravity_variant=variant):
                sid = f"ddg-agy-{variant}"
                rc_a, out_a, err_a = _run_dispatch(
                    harness="antigravity",
                    native_event="PreToolUse",
                    payload={
                        "conversationId": sid,
                        "workspacePaths": [str(self.repo)],
                        "toolCall": {"id": "tc-1", "name": "invoke_subagent", "args": args_obj},
                    },
                    hooks_root=self.hooks_root,
                    home_dir=self.home,
                )
                self.assertEqual(rc_a, 0)
                self.assertEqual(err_a, "")
                self.assertEqual(json.loads(out_a), {"decision": "allow"})

                rc_pre, out_pre, _ = _run_dispatch(
                    harness="antigravity",
                    native_event="PreInvocation",
                    payload={"conversationId": sid, "workspacePaths": [str(self.repo)], "invocationNum": 1},
                    hooks_root=self.hooks_root,
                    home_dir=self.home,
                )
                self.assertEqual(rc_pre, 0)
                injected = json.loads(out_pre)["injectSteps"][0]["systemMessage"]["systemMessage"]
                self.assertIn("invoke_subagent: 9/10 duty elements. Missing: md-prefix.", injected)

        # 3. Cursor preToolUse(Task) and subagentStart: passing silent, gap emits targeted context
        rc_ct_pass, out_ct_pass, _ = _run_dispatch(
            harness="cursor",
            native_event="subagentStart",
            payload={
                "conversation_id": "ddg-cur-pass",
                "cwd": str(self.repo),
                "task": _ddg_prompt_without(None),
                "subagent_type": "general-purpose",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_ct_pass, 0)
        self.assertEqual(json.loads(out_ct_pass), {})

        rc_ct, out_ct, _ = _run_dispatch(
            harness="cursor",
            native_event="preToolUse",
            payload={
                "conversation_id": "ddg-cur-1",
                "cwd": str(self.repo),
                "tool_name": "Task",
                "tool_input": {"task": _ddg_prompt_without("skills")},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_ct, 0)
        self.assertEqual(json.loads(out_ct), {"permission": "allow"})

        rc_cs, out_cs, _ = _run_dispatch(
            harness="cursor",
            native_event="subagentStart",
            payload={
                "conversation_id": "ddg-cur-2",
                "cwd": str(self.repo),
                "task": _ddg_prompt_without("WRITE_BLOCKED"),
                "subagent_type": "general-purpose",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cs, 0)
        self.assertIn("Missing: WRITE_BLOCKED.", json.loads(out_cs)["additional_context"])

        # 4. Codex spawn_agent unit check (gap + quiet pass)
        ctx = build_runtime_context(
            "codex",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        ev_codex_gap = CanonicalEvent(
            harness="codex",
            event="pre_tool_use",
            session_id="ddg-codex-1",
            cwd=str(self.repo),
            capability="subagent",
            native_tool="spawn_agent",
            prompt=_ddg_prompt_without("identity"),
        )
        v_codex = delegation_duty_guard.evaluate(ev_codex_gap, ctx, {"mode": "observe"})
        self.assertEqual(v_codex.action, "allow")
        self.assertEqual(v_codex.mode, "observe")
        self.assertIn("spawn_agent: 9/10 duty elements. Missing: identity.", v_codex.context)
        self.assertEqual(v_codex.telemetry[0]["d"]["tool"], "spawn_agent")
        self.assertEqual(v_codex.telemetry[0]["d"]["score"], 9)
        self.assertEqual(v_codex.telemetry[0]["d"]["total"], 10)

        ev_codex_pass = CanonicalEvent(
            harness="codex",
            event="pre_tool_use",
            session_id="ddg-codex-2",
            cwd=str(self.repo),
            capability="subagent",
            native_tool="spawn_agent",
            prompt=_ddg_prompt_without(None),
        )
        v_codex_pass = delegation_duty_guard.evaluate(ev_codex_pass, ctx, {"mode": "observe"})
        self.assertEqual(v_codex_pass.action, "allow")
        self.assertEqual(v_codex_pass.context, "")
        self.assertEqual(v_codex_pass.telemetry[0]["d"]["score"], 10)

    def test_audit_mission_brief_byte_budget_caps_and_exclusions(self) -> None:
        """#270: Observe-mode brief read-in-full byte total, exclusions, dedup, caps, and symlinks."""
        docs = self.repo / "docs"
        docs.mkdir()
        f_full_a = docs / "full-a.md"
        f_full_b = docs / "full-b.md"
        f_orient = docs / "orient-huge.md"
        f_front = docs / "front-huge.md"
        f_full_a.write_bytes(b"A" * 50_000)
        f_full_b.write_bytes(b"B" * 40_000)
        f_orient.write_bytes(b"O" * 200_000)
        f_front.write_bytes(b"F" * 200_000)

        brief = self.repo / ".scratch" / "M01-test-brief.md"
        brief.parent.mkdir(parents=True, exist_ok=True)
        brief.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: docs/full-a.md — read in full\n"
            "abcd-RC002: ./docs/full-a.md — read in full\n"  # duplicate path: counted ONCE
            "abcd-RC003: docs/full-b.md — read as system instructions\n"
            "abcd-RC004: docs/orient-huge.md — develop understanding for orientation and reference\n"
            "abcd-RC005: docs/front-huge.md — read frontmatter only\n",
            encoding="utf-8",
        )
        prompt = _ddg_prompt_without("brief") + f" Mission brief: {brief}"
        ctx = build_runtime_context(
            "antigravity",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        ev = CanonicalEvent(
            harness="antigravity",
            event="pre_tool_use",
            session_id="brief-budget-1",
            cwd=str(self.repo),
            capability="subagent",
            native_tool="invoke_subagent",
            prompt=prompt,
            subagent_type="self",
        )

        # Default threshold 81920 B: 50_000 + 40_000 = 90_000 > 81_920 -> warns (orient & frontmatter excluded!)
        v_default = delegation_duty_guard.evaluate(ev, ctx, {"mode": "observe"})
        self.assertEqual(v_default.action, "allow")
        self.assertIn("90000", v_default.context)
        self.assertIn("81920", v_default.context)
        self.assertEqual(v_default.telemetry[0]["d"]["brief_bytes"], 90_000)
        self.assertTrue(v_default.telemetry[0]["d"].get("brief_warnings"))

        # Custom threshold 100_000 B: 90_000 <= 100_000 -> quiet pass!
        v_high = delegation_duty_guard.evaluate(
            ev, ctx, {"mode": "observe", "brief_read_in_full_warn_bytes": 100_000}
        )
        self.assertEqual(v_high.action, "allow")
        self.assertEqual(v_high.context, "")
        self.assertEqual(v_high.telemetry[0]["d"]["brief_bytes"], 90_000)

        # Enforce mode: 10/10 + oversized brief warning MUST remain non-blocking (action="allow")!
        v_enf = delegation_duty_guard.evaluate(ev, ctx, {"mode": "enforce"})
        self.assertEqual(v_enf.action, "allow")
        self.assertIn("90000", v_enf.context)

        # Symlink loop in required-context and >100 files in a dir stay bounded and never hang/crash
        many_dir = self.repo / "many_rules"
        many_dir.mkdir()
        for idx in range(120):
            (many_dir / f"r{idx:03d}.md").write_bytes(b"x" * 100)
        loop_path = self.repo / "loop.md"
        try:
            loop_path.symlink_to(Path("loop.md"))
        except OSError:
            pass
        brief_many = self.repo / ".scratch" / "M02-many-brief.md"
        brief_many.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: loop.md — read in full\n"
            "abcd-RC002: many_rules/ — read in full\n",
            encoding="utf-8",
        )
        res_many = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_many}",
            harness="antigravity",
            subagent_type="self",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        self.assertLessEqual(res_many.stat_count, delegation_duty_guard.MAX_BRIEF_STAT_CALLS)
        self.assertEqual(res_many.read_in_full_bytes, 100 * delegation_duty_guard.MAX_BRIEF_STAT_CALLS)

        # Brief larger than 128 KB cap: content after 128 KB is not read
        huge_brief = self.repo / ".scratch" / "M03-huge-brief.md"
        huge_brief.write_text(
            "# Brief\n" + ("padding line\n" * 12_000) + "\n## required-context\nabcd-RC001: docs/full-a.md — read in full\n",
            encoding="utf-8",
        )
        res_huge = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {huge_brief}",
            harness="antigravity",
            subagent_type="self",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        self.assertEqual(res_huge.read_in_full_bytes, 0)

    def test_audit_mission_brief_duplicate_rules_modified_rules_and_foreign_cursor(self) -> None:
        """#270: Verbatim <user_rules>/self-prompt duplicates, modified_rules suppression, and foreign .cursor/AGENTS.md."""
        # Create repo rules & prompts on disk
        (self.repo / "AGENTS.md").write_text("# Repo AGENTS\n", encoding="utf-8")
        (self.repo / "GEMINI.md").write_text("# Repo GEMINI\n", encoding="utf-8")
        (self.repo / "CLAUDE.md").write_text("# Repo CLAUDE\n", encoding="utf-8")
        ag_rules = self.repo / ".agents" / "rules"
        ag_rules.mkdir(parents=True)
        (ag_rules / "always.md").write_text("---\ntrigger: always_on\n---\nBody\n", encoding="utf-8")
        (ag_rules / "cond.md").write_text("---\ntrigger: model_decision\n---\nBody\n", encoding="utf-8")
        ag_agents = self.repo / ".agents" / "agents"
        ag_agents.mkdir(parents=True)
        (ag_agents / "reviewer.md").write_text("# Reviewer prompt\n", encoding="utf-8")
        (ag_agents / "other.md").write_text("# Other prompt\n", encoding="utf-8")
        prompts_dir = self.repo / "agents" / "prompts"
        prompts_dir.mkdir(parents=True)
        (prompts_dir / "reviewer.md").write_text("# Mirror reviewer\n", encoding="utf-8")
        boot_dir = self.repo / "shared" / "antigravity" / "rules"
        boot_dir.mkdir(parents=True)
        (boot_dir / "aitools-bootstrap.md").write_text("---\ntrigger: always_on\n---\nBoot\n", encoding="utf-8")

        cc_repo_rules = self.repo / ".claude" / "rules"
        cc_repo_rules.mkdir(parents=True)
        (cc_repo_rules / "always-cc.md").write_text("# Always on CC rule\n", encoding="utf-8")
        (cc_repo_rules / "scoped-cc.md").write_text("---\npaths:\n  - scripts/**\n---\nScoped\n", encoding="utf-8")

        user_claude = self.home / ".claude"
        (user_claude / "rules").mkdir(parents=True)
        (user_claude / "CLAUDE.md").write_text("# User CLAUDE\n", encoding="utf-8")
        (user_claude / "rules" / "delegation.md").write_text("# User delegation rule\n", encoding="utf-8")

        # 1. Antigravity: flags AGENTS.md, GEMINI.md, trigger: always_on, own reviewer.md;
        #    NEVER flags retired aitools-bootstrap.md (#282), trigger: model_decision, ~/.claude/*, or other.md
        brief_agy = self.repo / ".scratch" / "M10-agy-brief.md"
        brief_agy.parent.mkdir(parents=True, exist_ok=True)
        brief_agy.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: AGENTS.md — read as system instructions\n"
            "abcd-RC002: GEMINI.md — read in full\n"
            "abcd-RC003: shared/antigravity/rules/aitools-bootstrap.md — read in full\n"
            "abcd-RC004: .agents/rules/always.md — read as system instructions\n"
            "abcd-RC005: .agents/rules/cond.md — read as system instructions\n"
            "abcd-RC006: ~/.claude/CLAUDE.md — read as system instructions\n"
            "abcd-RC007: ~/.claude/rules/delegation.md — read as system instructions\n"
            "abcd-RC008: .agents/agents/reviewer.md — read in full\n"
            "abcd-RC009: agents/prompts/reviewer.md — read in full\n"
            "abcd-RC010: .agents/agents/other.md — read in full\n",
            encoding="utf-8",
        )
        res_agy = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_agy}",
            harness="antigravity",
            subagent_type="reviewer",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        joined_agy = "\n".join(res_agy.warnings)
        for must_flag in ("AGENTS.md", "GEMINI.md", "always.md", "reviewer.md"):
            self.assertIn(must_flag, joined_agy, f"Expected {must_flag} flagged: {joined_agy!r}")
        for must_not_flag in ("aitools-bootstrap.md", "cond.md", "CLAUDE.md", "delegation.md", "other.md"):
            self.assertNotIn(must_not_flag, joined_agy, f"Must not flag {must_not_flag}: {joined_agy!r}")

        # 2. modified_rules: suppresses flagged paths (inline + bullet list)
        brief_mod = self.repo / ".scratch" / "M11-mod-brief.md"
        brief_mod.write_text(
            "# Brief\n\n## provenance\n"
            "- modified_rules:\n"
            "  - AGENTS.md\n"
            "  - .agents/rules/always.md\n"
            "\n## required-context\n"
            "abcd-RC001: AGENTS.md — read as system instructions\n"
            "abcd-RC002: .agents/rules/always.md — read as system instructions\n",
            encoding="utf-8",
        )
        res_mod = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_mod}",
            harness="antigravity",
            subagent_type="self",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        self.assertEqual(res_mod.warnings, [])

        # 3. Claude Code (general-purpose): flags user/repo CLAUDE.md + non-paths .claude/rules/*.md;
        #    NEVER flags paths: scoped rule, NEVER flags Explore/Plan subagents!
        brief_cc = self.repo / ".scratch" / "M12-cc-brief.md"
        brief_cc.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: ~/.claude/CLAUDE.md — read as system instructions\n"
            "abcd-RC002: CLAUDE.md — read as system instructions\n"
            "abcd-RC003: .claude/rules/always-cc.md — read as system instructions\n"
            "abcd-RC004: .claude/rules/scoped-cc.md — read as system instructions\n",
            encoding="utf-8",
        )
        res_cc = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_cc}",
            harness="claude-code",
            subagent_type="general-purpose",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        joined_cc = "\n".join(res_cc.warnings)
        self.assertIn("CLAUDE.md", joined_cc)
        self.assertIn("always-cc.md", joined_cc)
        self.assertNotIn("scoped-cc.md", joined_cc)

        for skip_type in ("Explore", "Plan"):
            res_skip = delegation_duty_guard.audit_mission_brief(
                f"Mission brief: {brief_cc}",
                harness="claude-code",
                subagent_type=skip_type,
                project_root=self.repo,
                cwd=self.repo,
                home=self.home,
            )
            self.assertEqual(res_skip.warnings, [], f"{skip_type} should not flag CC duplicates")

        # 4. Foreign .cursor/AGENTS.md in brief: negation-aware + deduplicated against prompt
        brief_cur_neg = self.repo / ".scratch" / "M13-curneg-brief.md"
        brief_cur_neg.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: user-scope CLAUDE.md (do NOT load ~/.cursor/AGENTS.md) — read as system instructions\n",
            encoding="utf-8",
        )
        self.assertEqual(
            delegation_duty_guard.audit_mission_brief(
                f"Mission brief: {brief_cur_neg}",
                harness="antigravity",
                subagent_type="self",
                project_root=self.repo,
                cwd=self.repo,
                home=self.home,
            ).warnings,
            [],
        )

        brief_cur_pos = self.repo / ".scratch" / "M14-curpos-brief.md"
        brief_cur_pos.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: ~/.cursor/AGENTS.md — read as system instructions\n",
            encoding="utf-8",
        )
        ctx_agy = build_runtime_context(
            "antigravity",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        ev_both = CanonicalEvent(
            harness="antigravity",
            event="pre_tool_use",
            session_id="dedup-cur",
            cwd=str(self.repo),
            capability="subagent",
            native_tool="invoke_subagent",
            prompt=_ddg_prompt_without("brief") + f" Mission brief: {brief_cur_pos}. Also read ~/.cursor/AGENTS.md.",
            subagent_type="self",
        )
        v_both = delegation_duty_guard.evaluate(ev_both, ctx_agy, {"mode": "enforce"})
        self.assertEqual(v_both.action, "allow")  # Non-blocking even in enforce!
        self.assertEqual(v_both.context.count(".cursor/AGENTS.md"), 1)

        # On Cursor itself, .cursor/AGENTS.md in brief is NOT foreign
        self.assertEqual(
            delegation_duty_guard.audit_mission_brief(
                f"Mission brief: {brief_cur_pos}",
                harness="cursor",
                subagent_type="self",
                project_root=self.repo,
                cwd=self.repo,
                home=self.home,
            ).warnings,
            [],
        )

    def test_audit_mission_brief_antigravity_option_agy_direct_native_rules(self) -> None:
        """Post-#282 Option AGY-Direct: recognize ~/.gemini/GEMINI.md and ~/.gemini/config/{AGENTS.md,GEMINI.md,rules/*}."""
        gem_root = self.home / ".gemini"
        gem_cfg = gem_root / "config"
        gem_rules = gem_cfg / "rules"
        gem_plugin_rules = gem_cfg / "plugins" / "aitools" / "rules"
        gem_rules.mkdir(parents=True)
        gem_plugin_rules.mkdir(parents=True)

        user_gem_md = gem_root / "GEMINI.md"
        user_gem_md.write_text("# Global GEMINI\n", encoding="utf-8")
        cfg_agents_md = gem_cfg / "AGENTS.md"
        cfg_agents_md.write_text("# Option AGY-Direct AGENTS\n", encoding="utf-8")
        cfg_gemini_md = gem_cfg / "GEMINI.md"
        cfg_gemini_md.write_text("# Option AGY-Direct GEMINI\n", encoding="utf-8")
        rules_agents_md = gem_rules / "AGENTS.md"
        rules_agents_md.write_text("# Rules AGENTS (no frontmatter)\n", encoding="utf-8")
        rules_always_md = gem_rules / "user-always.md"
        rules_always_md.write_text("---\ntrigger: always_on\n---\nAlways-on rule\n", encoding="utf-8")
        rules_plain_md = gem_rules / "user-plain.md"
        rules_plain_md.write_text("# Plain rule without frontmatter\n", encoding="utf-8")
        rules_model_md = gem_rules / "user-model.md"
        rules_model_md.write_text("---\ntrigger: model_decision\n---\nConditional rule\n", encoding="utf-8")
        retired_boot_md = gem_plugin_rules / "aitools-bootstrap.md"
        retired_boot_md.write_text("---\ntrigger: always_on\n---\nRetired bootstrap\n", encoding="utf-8")

        resolved_home = self.home.resolve()
        resolved_repo = self.repo.resolve()

        # 1. Exact label checks on _duplicate_auto_loaded_label()
        expected_labels = [
            (user_gem_md, "~/.gemini/GEMINI.md"),
            (cfg_agents_md, "~/.gemini/config/AGENTS.md"),
            (cfg_gemini_md, "~/.gemini/config/GEMINI.md"),
            (rules_agents_md, "~/.gemini/config/rules/AGENTS.md"),
            (rules_always_md, "~/.gemini/config/rules/user-always.md"),
            (rules_plain_md, None),
            (rules_model_md, None),
            (retired_boot_md, None),
        ]
        for path, expected in expected_labels:
            actual = delegation_duty_guard._duplicate_auto_loaded_label(
                path.resolve(),
                harness="antigravity",
                subagent_type="self",
                project_root=resolved_repo,
                home=resolved_home,
            )
            self.assertEqual(actual, expected, f"path={path}")

        # 1b. Unresolved alias path vs resolved home (reproduces Windows 8.3 RUNNER~1 vs runneradmin mismatch)
        alias_home = self.repo.parent / "home-alias"
        try:
            os.symlink(self.home, alias_home, target_is_directory=True)
        except OSError as exc:
            if os.name != "nt":
                raise
            if getattr(exc, "winerror", None) != 1314 and not isinstance(exc, PermissionError):
                raise
            alias_home = None
        if alias_home is not None:
            alias_gem = alias_home / ".gemini" / "GEMINI.md"
            self.assertEqual(
                delegation_duty_guard._duplicate_auto_loaded_label(
                    alias_gem,
                    harness="antigravity",
                    subagent_type="self",
                    project_root=resolved_repo,
                    home=resolved_home,
                ),
                "~/.gemini/GEMINI.md",
                "alias path vs resolved home must still resolve relative to home",
            )

        # 2. End-to-end audit_mission_brief flags all 5 Option AGY-Direct paths and skips non-always_on & retired bootstrap
        brief = self.repo / ".scratch" / "M15-agy-direct-brief.md"
        brief.parent.mkdir(parents=True, exist_ok=True)
        brief.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: ~/.gemini/GEMINI.md — read as system instructions\n"
            "abcd-RC002: ~/.gemini/config/AGENTS.md — read as system instructions\n"
            "abcd-RC003: ~/.gemini/config/GEMINI.md — read as system instructions\n"
            "abcd-RC004: ~/.gemini/config/rules/AGENTS.md — read as system instructions\n"
            "abcd-RC005: ~/.gemini/config/rules/user-always.md — read as system instructions\n"
            "abcd-RC006: ~/.gemini/config/rules/user-plain.md — read as system instructions\n"
            "abcd-RC007: ~/.gemini/config/rules/user-model.md — read as system instructions\n"
            "abcd-RC008: ~/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md — read in full\n",
            encoding="utf-8",
        )
        res = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief}",
            harness="antigravity",
            subagent_type="self",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        joined = "\n".join(res.warnings)
        for must_flag in (
            "~/.gemini/GEMINI.md",
            "~/.gemini/config/AGENTS.md",
            "~/.gemini/config/GEMINI.md",
            "~/.gemini/config/rules/AGENTS.md",
            "~/.gemini/config/rules/user-always.md",
        ):
            self.assertIn(must_flag, joined, f"Expected {must_flag} flagged: {joined!r}")
        for must_not_flag in ("user-plain.md", "user-model.md", "aitools-bootstrap.md"):
            self.assertNotIn(must_not_flag, joined, f"Must not flag {must_not_flag}: {joined!r}")

        # 3. modified_rules: suppresses flagged Option AGY-Direct paths
        brief_mod = self.repo / ".scratch" / "M16-agy-direct-mod-brief.md"
        brief_mod.write_text(
            "# Brief\n\n## provenance\n"
            "- modified_rules: ~/.gemini/config/AGENTS.md, ~/.gemini/config/rules/user-always.md\n"
            "\n## required-context\n"
            "abcd-RC001: ~/.gemini/config/AGENTS.md — read as system instructions\n"
            "abcd-RC002: ~/.gemini/config/rules/user-always.md — read as system instructions\n",
            encoding="utf-8",
        )
        res_mod = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_mod}",
            harness="antigravity",
            subagent_type="self",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        self.assertEqual(res_mod.warnings, [])

        # 4. On Claude Code, ~/.gemini/config/* paths are NOT flagged as auto-loaded duplicates
        res_cc = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief}",
            harness="claude-code",
            subagent_type="general-purpose",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        self.assertEqual(res_cc.warnings, [])

    def test_enforce_mode_never_blocks_advisories_when_score_is_ten(self) -> None:
        """#269/#270: Advisories (Skill overrides, level>=2) are strictly non-blocking even in enforce mode."""
        ctx = build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        prompt = (
            _ddg_prompt_without("identity")
            + " You are M2-Ship, delegated by M1 (level 2)."
            + "\nSkill overrides: none.\nObjectives: Ship via shipping.md and PAUSE — NEVER merge."
        )
        ev = CanonicalEvent(
            harness="claude-code",
            event="pre_tool_use",
            session_id="enf-adv-1",
            cwd=str(self.repo),
            capability="subagent",
            native_tool="Agent",
            prompt=prompt,
            subagent_type="general-purpose",
        )
        verdict = delegation_duty_guard.evaluate(ev, ctx, {"mode": "enforce"})
        self.assertEqual(verdict.action, "allow")
        self.assertEqual(verdict.mode, "observe")
        self.assertIn("Skill overrides", verdict.context)
        self.assertIn("Level 2", verdict.context)
        self.assertEqual(verdict.telemetry[0]["d"]["score"], 10)
        self.assertEqual(verdict.telemetry[0]["d"]["total"], 10)
        self.assertEqual(len(verdict.telemetry[0]["d"]["advisories"]), 2)

    def test_audit_mission_brief_spaces_in_path_and_dash_inside_rc_instruction(self) -> None:
        """Important #5 & #6: spaces in brief path fallback + RC instruction containing ' - ' / ' -- '."""
        big_spec = self.repo / "spec.md"
        big_spec.write_bytes(b"S" * 90_000)

        # Important #5: brief located under a directory containing spaces
        spaced_dir = self.repo / "dir with space" / "sub folder"
        spaced_dir.mkdir(parents=True)
        spaced_brief = spaced_dir / "M1-spaced-brief.md"
        spaced_brief.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: spec.md — read in full\n",
            encoding="utf-8",
        )
        for prompt_fmt in (
            f"Before any other work, read your mission brief in full:\n{spaced_brief}\n",
            f"Mission brief: {spaced_brief}",
            f"Read `{spaced_brief}` before acting.",
        ):
            with self.subTest(spaced_prompt=prompt_fmt):
                res_space = delegation_duty_guard.audit_mission_brief(
                    prompt_fmt,
                    harness="antigravity",
                    project_root=self.repo,
                    cwd=self.repo,
                    home=self.home,
                    warn_bytes=81_920,
                )
                self.assertEqual(Path(res_space.brief_path).resolve(), spaced_brief.resolve())
                self.assertEqual(res_space.read_in_full_bytes, 90_000)
                self.assertTrue(any("90000" in w for w in res_space.warnings), res_space.warnings)

        # Important #6: RC lines whose instructions contain ' - ' or ' -- ' are NOT truncated by last-dash split
        brief_dash = self.repo / ".scratch" / "M2-dash-brief.md"
        brief_dash.parent.mkdir(parents=True, exist_ok=True)
        brief_dash.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: spec.md — read in full (sections 1 - 3)\n"
            "abcd-RC002: spec.md — read in full -- focus on edge cases\n",
            encoding="utf-8",
        )
        res_dash = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_dash}",
            harness="antigravity",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
            warn_bytes=81_920,
        )
        self.assertEqual(res_dash.read_in_full_bytes, 90_000)
        self.assertTrue(any("90000" in w for w in res_dash.warnings), res_dash.warnings)

        # Non-full instruction containing a spaced dash remains excluded
        brief_nonfull = self.repo / ".scratch" / "M3-nonfull-dash-brief.md"
        brief_nonfull.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: spec.md — develop understanding (sections 1 - 3)\n",
            encoding="utf-8",
        )
        res_nonfull = delegation_duty_guard.audit_mission_brief(
            f"Mission brief: {brief_nonfull}",
            harness="antigravity",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
            warn_bytes=81_920,
        )
        self.assertEqual(res_nonfull.read_in_full_bytes, 0)
        self.assertEqual(res_nonfull.warnings, [])


_MP_ENV = "ANTHROPIC_DEFAULT_OPUS_MODEL"
_MP_POLICY: dict[str, Any] = {
    "rule": "D-DEL17",
    "harnesses": ["claude-code"],
    "model": "opus",
    "effort": "high",
    "alias_env": _MP_ENV,
    "alias_model": "claude-opus-5-5",
    "superseded_types": ["code-delegate", "rfc-delegate"],
}
_MP_PREFIX = "model policy (D-DEL17):"
_MP_COMPLIANT: dict[str, Any] = {"model": "opus", "effort": "high", "subagent_type": "general-purpose"}
_MP_UNSET = object()


@contextlib.contextmanager
def _alias_env(value: Any):
    """Set (str) or remove (`_MP_UNSET`) the alias variable in os.environ for one block.

    Cursor compat signals are cleared too, so a run inside Cursor stays hermetic.
    """
    with mock.patch.dict(os.environ):
        for cursor_var in ("CURSOR_PLUGIN_ROOT", "CURSOR_VERSION", "CURSOR_PROJECT_DIR"):
            os.environ.pop(cursor_var, None)
        if value is _MP_UNSET:
            os.environ.pop(_MP_ENV, None)
        else:
            os.environ[_MP_ENV] = value
        yield


def _mp_lines(context: str) -> list[str]:
    return [line for line in context.splitlines() if _MP_PREFIX in line]


class DelegationDutyGuardModelPolicyTests(unittest.TestCase):
    """D-DEL17 model-policy check in delegation_duty_guard: Claude Code only, advisory, never blocks."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _event(
        self,
        tool_input: dict[str, Any],
        *,
        harness: str = "claude-code",
        native_tool: str = "Agent",
        with_prompt: bool = True,
        subagent_type: str | None = None,
    ) -> CanonicalEvent:
        ti = dict(tool_input)
        prompt = _ddg_prompt_without(None) if with_prompt else ""
        if with_prompt:
            ti.setdefault("prompt", prompt)
        raw = {"session_id": "mp", "cwd": str(self.repo), "tool_name": native_tool, "tool_input": ti}
        st = subagent_type if subagent_type is not None else str(ti.get("subagent_type", ""))
        return CanonicalEvent(
            harness=harness,
            event="pre_tool_use",
            session_id="mp",
            cwd=str(self.repo),
            capability="subagent",
            native_tool=native_tool,
            prompt=prompt,
            subagent_type=st,
            raw=raw,
        )

    def _evaluate(
        self,
        event: CanonicalEvent,
        *,
        mode: str = "observe",
        policy: Any = _MP_POLICY,
        alias: Any = "claude-opus-5-5",
    ):
        ctx = build_runtime_context(
            event.harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        cfg: dict[str, Any] = {"mode": mode}
        if policy is not None:
            cfg["model_policy"] = policy
        with _alias_env(alias):
            return delegation_duty_guard.evaluate(event, ctx, cfg)

    def test_compliant_launch_is_fully_silent_and_logs_ok(self) -> None:
        v = self._evaluate(self._event(_MP_COMPLIANT))
        self.assertEqual(v.action, "allow")
        self.assertEqual(v.context, "")
        self.assertEqual(
            v.telemetry[0]["d"]["model_policy"],
            {
                "result": "ok",
                "model": "opus",
                "effort": "high",
                "subagent_type": "general-purpose",
                "alias": "claude-opus-5-5",
            },
        )
        # Case-insensitive after strip; an absent effort key gives no finding.
        v_case = self._evaluate(self._event({"model": " OPUS ", "subagent_type": "general-purpose"}))
        self.assertEqual(v_case.context, "")
        self.assertEqual(v_case.telemetry[0]["d"]["model_policy"]["result"], "ok")
        self.assertEqual(v_case.telemetry[0]["d"]["model_policy"]["effort"], "")

    def test_no_model_and_other_model_are_named_advisories(self) -> None:
        for tool_input, tool in (
            ({"subagent_type": "general-purpose"}, "Agent"),
            ({"model": "", "subagent_type": "general-purpose"}, "Agent"),
            ({"subagent_type": "general-purpose"}, "Task"),
        ):
            with self.subTest(tool_input=tool_input, tool=tool):
                v = self._evaluate(self._event(tool_input, native_tool=tool))
                self.assertEqual(v.action, "allow")
                self.assertEqual(v.mode, "observe")
                self.assertEqual(v.telemetry[0]["d"]["model_policy"]["result"], "no-model")
                lines = _mp_lines(v.context)
                self.assertEqual(len(lines), 1, v.context)
                self.assertTrue(lines[0].startswith(f"[delegation-guard] {tool} advisory: {_MP_PREFIX}"), lines)
                self.assertIn('model: "opus"', lines[0])
                self.assertIn('effort: "high"', lines[0])
                self.assertIn("general-purpose", lines[0])

        for other in ("fable", "sonnet"):
            with self.subTest(model=other):
                v = self._evaluate(self._event({"model": other, "effort": "high", "subagent_type": "general-purpose"}))
                self.assertEqual(v.telemetry[0]["d"]["model_policy"]["result"], "other-model")
                self.assertEqual(v.telemetry[0]["d"]["model_policy"]["model"], other)
                lines = _mp_lines(v.context)
                self.assertEqual(len(lines), 1, v.context)
                self.assertIn(f'"{other}"', lines[0])

    def test_superseded_type_with_and_without_model(self) -> None:
        v = self._evaluate(self._event({"subagent_type": "code-delegate"}))
        self.assertEqual(v.telemetry[0]["d"]["model_policy"]["result"], "no-model,superseded-type")
        self.assertEqual(v.telemetry[0]["d"]["model_policy"]["subagent_type"], "code-delegate")
        lines = _mp_lines(v.context)
        self.assertEqual(len(lines), 2, v.context)
        self.assertTrue(any('"code-delegate"' in line for line in lines), lines)

        v_model = self._evaluate(self._event({"model": "opus", "effort": "high", "subagent_type": "code-delegate"}))
        self.assertEqual(v_model.telemetry[0]["d"]["model_policy"]["result"], "superseded-type")
        self.assertEqual(len(_mp_lines(v_model.context)), 1)

        # Type only on the canonical event (no tool_input.subagent_type)
        v_ev = self._evaluate(self._event({"model": "opus"}, subagent_type="rfc-delegate"))
        self.assertEqual(v_ev.telemetry[0]["d"]["model_policy"]["result"], "superseded-type")
        self.assertIn('"rfc-delegate"', v_ev.context)

    def test_other_effort_only_when_effort_key_present(self) -> None:
        v = self._evaluate(self._event({"model": "opus", "effort": "medium", "subagent_type": "general-purpose"}))
        self.assertEqual(v.telemetry[0]["d"]["model_policy"]["result"], "other-effort")
        self.assertEqual(v.telemetry[0]["d"]["model_policy"]["effort"], "medium")
        lines = _mp_lines(v.context)
        self.assertEqual(len(lines), 1, v.context)
        self.assertIn('"medium"', lines[0])

        v_absent = self._evaluate(self._event({"model": "opus", "subagent_type": "general-purpose"}))
        self.assertEqual(v_absent.context, "")

    def test_alias_variable_unset_empty_and_other_value(self) -> None:
        for alias in (_MP_UNSET, ""):
            with self.subTest(alias=alias):
                v = self._evaluate(self._event(_MP_COMPLIANT), alias=alias)
                self.assertEqual(v.action, "allow")
                mp = v.telemetry[0]["d"]["model_policy"]
                self.assertEqual(mp["result"], "alias-unset")
                self.assertEqual(mp["alias"], "")
                lines = _mp_lines(v.context)
                self.assertEqual(len(lines), 1, v.context)
                self.assertIn(_MP_ENV, lines[0])
                self.assertIn("newest Opus", lines[0])
                self.assertIn(f"{_MP_ENV}=claude-opus-5-5", lines[0])
                self.assertIn("restart", lines[0])
                # The settings are the user's: the line asks for a report, not a change (RFC 0006 B.1)
                self.assertIn("do not change it yourself", lines[0])
                self.assertNotIn("set ANTHROPIC", lines[0])

        v_other = self._evaluate(self._event(_MP_COMPLIANT), alias="claude-opus-5-6")
        mp_other = v_other.telemetry[0]["d"]["model_policy"]
        self.assertEqual(mp_other["result"], "alias-other")
        self.assertEqual(mp_other["alias"], "claude-opus-5-6")
        lines_other = _mp_lines(v_other.context)
        self.assertEqual(len(lines_other), 1, v_other.context)
        self.assertIn('"claude-opus-5-6"', lines_other[0])
        self.assertIn(f"{_MP_ENV}=claude-opus-5-5", lines_other[0])

    def test_all_findings_together_have_no_file_paths(self) -> None:
        v = self._evaluate(
            self._event({"model": "fable", "effort": "low", "subagent_type": "rfc-delegate"}),
            alias="claude-opus-5-6",
        )
        self.assertEqual(
            v.telemetry[0]["d"]["model_policy"]["result"],
            "other-model,superseded-type,other-effort,alias-other",
        )
        lines = _mp_lines(v.context)
        self.assertEqual(len(lines), 4, v.context)
        for line in lines:
            self.assertNotIn("/", line, line)
            self.assertNotIn("\\", line, line)
            self.assertNotIn(".json", line, line)

    def test_other_harnesses_and_grok_compat_get_no_check_or_telemetry(self) -> None:
        for harness, tool in (("antigravity", "invoke_subagent"), ("codex", "spawn_agent")):
            with self.subTest(harness=harness):
                v = self._evaluate(self._event({}, harness=harness, native_tool=tool), alias=_MP_UNSET)
                self.assertEqual(v.context, "")
                self.assertNotIn("model_policy", v.telemetry[0]["d"])
        # Grok Build spawn_subagent arriving through the claude-code compat path is not a Claude Code launch
        v_grok = self._evaluate(self._event({}, native_tool="spawn_subagent"), alias=_MP_UNSET)
        self.assertEqual(v_grok.context, "")
        self.assertNotIn("model_policy", v_grok.telemetry[0]["d"])

    def test_cursor_compat_task_launch_gets_no_check(self) -> None:
        # Cursor runs the hooks of ~/.claude/settings.json as harness claude-code and
        # names its launch tool Task; its CURSOR_* signals mark it (as in dedup.py).
        for cursor_var in ("CURSOR_PLUGIN_ROOT", "CURSOR_VERSION", "CURSOR_PROJECT_DIR"):
            with self.subTest(cursor_var=cursor_var):
                with mock.patch.dict(os.environ, {cursor_var: "1"}):
                    ev = self._event({"subagent_type": "general-purpose"}, native_tool="Task")
                    ctx = build_runtime_context(
                        ev.harness,
                        hooks_root=self.hooks_root,
                        cwd=self.repo,
                        env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
                    )
                    os.environ.pop(_MP_ENV, None)
                    v = delegation_duty_guard.evaluate(ev, ctx, {"mode": "observe", "model_policy": _MP_POLICY})
                self.assertEqual(v.context, "")
                self.assertNotIn("model_policy", v.telemetry[0]["d"])
        # An empty signal is not a Cursor launch
        with mock.patch.dict(os.environ, {"CURSOR_VERSION": ""}):
            os.environ.pop(_MP_ENV, None)
            v_empty = delegation_duty_guard.evaluate(
                self._event({"subagent_type": "general-purpose"}, native_tool="Task"),
                build_runtime_context(
                    "claude-code",
                    hooks_root=self.hooks_root,
                    cwd=self.repo,
                    env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
                ),
                {"mode": "observe", "model_policy": _MP_POLICY},
            )
        self.assertEqual(v_empty.telemetry[0]["d"]["model_policy"]["result"], "no-model,alias-unset")

    def test_no_or_malformed_policy_config_gives_no_finding(self) -> None:
        for policy in (None, "D-DEL17", {"rule": "D-DEL17", "harnesses": ["codex"], "model": "opus"}):
            with self.subTest(policy=policy):
                v = self._evaluate(self._event({"subagent_type": "code-delegate"}), policy=policy, alias=_MP_UNSET)
                self.assertEqual(v.context, "")
                self.assertNotIn("model_policy", v.telemetry[0]["d"])

    def test_enforce_mode_never_blocks_on_model_findings(self) -> None:
        v = self._evaluate(self._event({"subagent_type": "general-purpose"}), mode="enforce")
        self.assertEqual(v.action, "allow")
        self.assertIn(_MP_PREFIX, v.context)
        self.assertEqual(v.telemetry[0]["d"]["score"], 10)
        self.assertEqual(v.telemetry[0]["d"]["model_policy"]["result"], "no-model")

        # A duty-element gap still denies in enforce (existing behaviour); the model line rides along
        ev_gap = self._event({"subagent_type": "general-purpose", "prompt": _ddg_prompt_without("OL")})
        ev_gap = dataclasses.replace(ev_gap, prompt=_ddg_prompt_without("OL"))
        v_gap = self._evaluate(ev_gap, mode="enforce")
        self.assertEqual(v_gap.action, "deny")
        self.assertIn("Missing: OL.", v_gap.reason)
        self.assertIn(_MP_PREFIX, v_gap.reason)

    def test_no_prompt_path_still_reports_model_findings(self) -> None:
        v = self._evaluate(self._event({"description": "x", "subagent_type": "general-purpose"}, with_prompt=False))
        self.assertEqual(v.action, "allow")
        self.assertIn(delegation_duty_guard.REMINDER, v.context)
        self.assertIn("no prompt in the input", v.context)
        self.assertIn(_MP_PREFIX, v.context)
        d = v.telemetry[0]["d"]
        self.assertEqual(d["checked"], 0)
        self.assertEqual(d["model_policy"]["result"], "no-model")

    def test_dispatch_e2e_telemetry_shape_and_wire_output(self) -> None:
        entry: dict[str, Any] = {
            "id": "delegation-duty-guard",
            "event": "pre_tool_use",
            "group": "subagent",
            "capabilities": ["subagent"],
            "harnesses": ["*"],
            "runner": "python",
            "module": "ait_hooks.hooks.delegation_duty_guard",
            "mode": {"claude-code": "observe", "default": "observe"},
            "config": {"model_policy": _MP_POLICY},
        }
        _write_manifest(self.hooks_root, [entry])

        def payload(sid: str, tool_input: dict[str, Any]) -> dict[str, Any]:
            ti = {"description": "t", "prompt": _ddg_prompt_without(None), **tool_input}
            return {
                "session_id": sid,
                "cwd": str(self.repo),
                "hook_event_name": "PreToolUse",
                "tool_name": "Agent",
                "tool_input": ti,
            }

        with _alias_env("claude-opus-5-5"):
            rc, out, err = _run_dispatch(
                harness="claude-code",
                native_event="PreToolUse",
                payload=payload("mp-ok", _MP_COMPLIANT),
                hooks_root=self.hooks_root,
                home_dir=self.home,
            )
        self.assertEqual((rc, out, err), (0, "", ""))
        ev_file = self.repo / ".scratch" / "session-mp-ok" / "events.jsonl"
        rec = json.loads(ev_file.read_text(encoding="utf-8").splitlines()[0])
        self.assertEqual(
            rec["d"],
            {
                "score": 10,
                "total": 10,
                "missing": "",
                "mode": "observe",
                "tool": "Agent",
                "checked": 1,
                "model_policy": {
                    "result": "ok",
                    "model": "opus",
                    "effort": "high",
                    "subagent_type": "general-purpose",
                    "alias": "claude-opus-5-5",
                },
            },
        )
        keys = list(rec["d"].keys())
        self.assertEqual(keys[keys.index("checked") + 1], "model_policy")

        with _alias_env(_MP_UNSET):
            rc_v, out_v, _err_v = _run_dispatch(
                harness="claude-code",
                native_event="PreToolUse",
                payload=payload("mp-bad", {"subagent_type": "code-delegate"}),
                hooks_root=self.hooks_root,
                home_dir=self.home,
            )
        self.assertEqual(rc_v, 0)
        ctx_text = json.loads(out_v)["hookSpecificOutput"]["additionalContext"]
        self.assertIn("D-DEL17", ctx_text)
        self.assertEqual(len(_mp_lines(ctx_text)), 3, ctx_text)

        entry["mode"] = {"claude-code": "enforce", "default": "enforce"}
        _write_manifest(self.hooks_root, [entry])
        with _alias_env(_MP_UNSET):
            rc_e, out_e, _err_e = _run_dispatch(
                harness="claude-code",
                native_event="PreToolUse",
                payload=payload("mp-enf", {"model": "sonnet"}),
                hooks_root=self.hooks_root,
                home_dir=self.home,
            )
        self.assertEqual(rc_e, 0)
        self.assertIn("D-DEL17", json.loads(out_e)["hookSpecificOutput"]["additionalContext"])


class BlockedSubagentGuardTests(unittest.TestCase):
    """Unit & E2E tests for declarative blocked_subagent_guard (bccg + bea parity)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "blocked-subagent-guard",
                    "event": "pre_tool_use",
                    "group": "guards",
                    "capabilities": ["subagent"],
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.blocked_subagent_guard",
                    "mode": "enforce",
                }
            ],
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_defaults_block_claude_code_guide_and_explore_and_allow_general_purpose(self) -> None:
        ctx = build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

        # claude-code-guide -> deny + permission_decision + src: "bccg"
        ev_ccg = CanonicalEvent(
            harness="claude-code",
            event="pre_tool_use",
            capability="subagent",
            native_tool="Agent",
            subagent_type="claude-code-guide",
        )
        v_ccg = blocked_subagent_guard.evaluate(ev_ccg, ctx, {})
        self.assertEqual(v_ccg.hook_id, "blocked-subagent-guard")
        self.assertEqual(v_ccg.action, "deny")
        self.assertEqual(v_ccg.mode, "enforce")
        self.assertEqual(v_ccg.metadata.get("claude_style"), "permission_decision")
        self.assertIn("claude-code-guide subagent is DENIED", v_ccg.reason)
        self.assertIn("issue #34730", v_ccg.reason)
        self.assertIn("code.claude.com/docs/en/hooks.md", v_ccg.reason)
        self.assertEqual(
            v_ccg.telemetry,
            [{"type": "hook_block", "src": "bccg", "d": {"blocked": "claude-code-guide"}}],
        )

        # Explore -> deny + permission_decision + src: "bea"
        ev_exp = CanonicalEvent(
            harness="claude-code",
            event="pre_tool_use",
            capability="subagent",
            native_tool="Agent",
            subagent_type="Explore",
        )
        v_exp = blocked_subagent_guard.evaluate(ev_exp, ctx, {})
        self.assertEqual(v_exp.action, "deny")
        self.assertEqual(v_exp.metadata.get("claude_style"), "permission_decision")
        self.assertEqual(
            v_exp.reason,
            "The 'Explore' subagent is DISABLED in this harness by operator policy. "
            "Use subagent_type 'general-purpose' instead for read-only research, search, "
            "and multi-file exploration. DO NOT retry this call with 'Explore'.",
        )
        self.assertEqual(
            v_exp.telemetry,
            [{"type": "hook_block", "src": "bea", "d": {"blocked": "Explore"}}],
        )

        # general-purpose and non-matching types allowed silently
        for allowed_type in ("general-purpose", "Plan", "explore", ""):
            with self.subTest(subagent_type=allowed_type):
                ev_ok = CanonicalEvent(
                    harness="claude-code",
                    event="pre_tool_use",
                    capability="subagent",
                    native_tool="Agent",
                    subagent_type=allowed_type,
                )
                v_ok = blocked_subagent_guard.evaluate(ev_ok, ctx, {})
                self.assertEqual(v_ok.action, "allow")
                self.assertEqual(v_ok.reason, "")
                self.assertEqual(v_ok.telemetry, [])

    def test_custom_blocked_types_config_extensibility(self) -> None:
        ctx = build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        cfg = {
            "blocked_types": {
                "LegacyBot": {
                    "reason": "LegacyBot is retired. Use general-purpose.",
                    "src": "blb",
                    "claude_style": "permission_decision",
                }
            }
        }
        v_custom = blocked_subagent_guard.evaluate(
            CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                capability="subagent",
                native_tool="Agent",
                subagent_type="LegacyBot",
            ),
            ctx,
            cfg,
        )
        self.assertEqual(v_custom.action, "deny")
        self.assertEqual(v_custom.reason, "LegacyBot is retired. Use general-purpose.")
        self.assertEqual(v_custom.telemetry, [{"type": "hook_block", "src": "blb", "d": {"blocked": "LegacyBot"}}])

        # Explore not in custom map -> allowed
        v_exp = blocked_subagent_guard.evaluate(
            CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                capability="subagent",
                native_tool="Agent",
                subagent_type="Explore",
            ),
            ctx,
            cfg,
        )
        self.assertEqual(v_exp.action, "allow")

    def test_e2e_dispatch_claude_permission_decision_antigravity_and_cursor(self) -> None:
        # 1. Claude Code: exit 0 + hookSpecificOutput.permissionDecision == "deny"
        for sub_type, expected_src in (("claude-code-guide", "bccg"), ("Explore", "bea")):
            with self.subTest(claude_blocked=sub_type):
                sid = f"bsg-cc-{expected_src}"
                rc, out, err = _run_dispatch(
                    harness="claude-code",
                    native_event="PreToolUse",
                    payload={
                        "session_id": sid,
                        "cwd": str(self.repo),
                        "hook_event_name": "PreToolUse",
                        "tool_name": "Agent",
                        "tool_input": {"prompt": "hi", "subagent_type": sub_type},
                    },
                    hooks_root=self.hooks_root,
                    home_dir=self.home,
                )
                self.assertEqual(rc, 0)
                self.assertEqual(err, "")
                hso = json.loads(out)["hookSpecificOutput"]
                self.assertEqual(hso["hookEventName"], "PreToolUse")
                self.assertEqual(hso["permissionDecision"], "deny")
                self.assertIn(sub_type, hso["permissionDecisionReason"])

                ev_file = self.repo / ".scratch" / f"session-{sid}" / "events.jsonl"
                recs = [json.loads(line) for line in ev_file.read_text(encoding="utf-8").splitlines() if line.strip()]
                self.assertTrue(
                    any(r.get("type") == "hook_block" and r.get("src") == expected_src and r.get("d", {}).get("blocked") == sub_type for r in recs)
                )

        # Allowed type on Claude Code: exit 0, empty stdout/stderr
        rc_ok, out_ok, err_ok = _run_dispatch(
            harness="claude-code",
            native_event="PreToolUse",
            payload={
                "session_id": "bsg-cc-ok",
                "cwd": str(self.repo),
                "hook_event_name": "PreToolUse",
                "tool_name": "Agent",
                "tool_input": {"prompt": "hi", "subagent_type": "general-purpose"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual((rc_ok, out_ok, err_ok), (0, "", ""))

        # 2. Antigravity invoke_subagent with TypeName Explore -> {"decision":"deny","reason":...}
        rc_a, out_a, err_a = _run_dispatch(
            harness="antigravity",
            native_event="PreToolUse",
            payload={
                "conversationId": "bsg-agy-1",
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-bsg",
                    "name": "invoke_subagent",
                    "args": {"TypeName": "Explore", "Role": "Explorer", "Prompt": "find files"},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_a, 0)
        self.assertEqual(err_a, "")
        agy_json = json.loads(out_a)
        self.assertEqual(agy_json["decision"], "deny")
        self.assertIn("Explore", agy_json["reason"])

        # 3. Cursor Task with subagent_type Explore -> {"permission":"deny",...}
        rc_c, out_c, err_c = _run_dispatch(
            harness="cursor",
            native_event="preToolUse",
            payload={
                "conversation_id": "bsg-cur-1",
                "cwd": str(self.repo),
                "tool_name": "Task",
                "tool_input": {"task": "find files", "subagent_type": "Explore"},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_c, 0)
        self.assertEqual(err_c, "")
        cur_json = json.loads(out_c)
        self.assertEqual(cur_json["permission"], "deny")
        self.assertIn("Explore", cur_json["agent_message"])


class PartialReadGuardTests(unittest.TestCase):
    """Unit & E2E tests for observe-mode PostToolUse partial_read_guard (#269/#270)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name).resolve()
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.state_tmp = self.tmp_path / "state-tmp"
        self.state_tmp.mkdir()
        self.hooks_root = self.tmp_path / "hooks"
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.session_dir = self.repo / ".scratch" / "session-prg-1"
        self.session_dir.mkdir(parents=True)
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "partial-read-guard",
                    "event": "post_tool_use",
                    "group": "file_read",
                    "capabilities": ["file_read"],
                    "harnesses": ["antigravity", "cursor", "grok-tui", "gemini-cli"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.partial_read_guard",
                    "mode": {
                        "antigravity": "observe",
                        "cursor": "observe",
                        "grok-tui": "observe",
                        "gemini-cli": "observe",
                        "default": "observe",
                    },
                    "config": {
                        "tmp_root": str(self.state_tmp),
                    },
                }
            ],
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "antigravity", *, session_dir: Path | None = None) -> RuntimeContext:
        ctx = build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )
        ctx.session_dir = session_dir if session_dir is not None else self.session_dir
        return ctx

    def _cfg(self, **overrides: Any) -> dict[str, Any]:
        cfg: dict[str, Any] = {"mode": "observe", "tmp_root": self.state_tmp}
        cfg.update(overrides)
        return cfg

    def test_tier1_byte_cap_line_cap_generic_markers_and_eof_clearing(self) -> None:
        ctx = self._ctx("cursor")

        # 1a. Tier 1 byte-cap ("Partial read ... truncated at the 46080-byte limit ... ByteOffset=46080")
        ev_byte = CanonicalEvent(
            harness="cursor",
            event="post_tool_use",
            session_id="prg-t1-byte",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="Read",
            file_path=str(self.repo / "shared" / "skills" / "delegate" / "SKILL.md"),
            tool_response=(
                "Partial read (lines 1-283 of 283). Showing bytes 0-46080 of 53385 in this line range, "
                "truncated at the 46080-byte limit. To read the rest of this line range, call this tool "
                "again with the same StartLine and EndLine and ByteOffset=46080."
            ),
        )
        v_byte = partial_read_guard.evaluate(ev_byte, ctx, self._cfg())
        self.assertEqual(v_byte.hook_id, "partial-read-guard")
        self.assertEqual(v_byte.action, "allow")
        self.assertEqual(v_byte.mode, "observe")
        self.assertIn("delegate/SKILL.md", v_byte.context)
        self.assertIn("ByteOffset=46080", v_byte.context)
        self.assertEqual(
            v_byte.telemetry,
            [{"type": "hook_warn", "src": "prg", "d": {"file": "delegate/SKILL.md", "kind": "byte_cap", "uncontinued": 0}}],
        )

        # 1b. Final byte-offset chunk still says "Partial read" without "truncated at" -> reaches EOF, clears silently!
        ev_byte_eof = CanonicalEvent(
            harness="cursor",
            event="post_tool_use",
            session_id="prg-t1-byte",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="Read",
            file_path=str(self.repo / "shared" / "skills" / "delegate" / "SKILL.md"),
            read_range={"byte_offset": 46080},
            tool_response=(
                "Partial read (lines 1-283 of 283). Showing bytes 46080-53385 of 53385 in this line range."
            ),
        )
        v_byte_eof = partial_read_guard.evaluate(ev_byte_eof, ctx, self._cfg())
        self.assertEqual(v_byte_eof.action, "allow")
        self.assertEqual(v_byte_eof.context, "")
        self.assertEqual(v_byte_eof.telemetry, [])

        # 2a. Tier 1 line-cap ("Showing lines 1-800 of 1200" -- NO "Partial read" substring!)
        ev_line = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="prg-t1-line",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="read_file",
            file_path=str(self.repo / "CLAUDE.md"),
            tool_response="Showing lines 1-800 of 1200\n1: # Header",
        )
        v_line = partial_read_guard.evaluate(ev_line, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_line.action, "allow")
        self.assertIn("CLAUDE.md", v_line.context)
        self.assertIn("offset=801", v_line.context)
        self.assertEqual(
            v_line.telemetry,
            [{"type": "hook_warn", "src": "prg", "d": {"file": "CLAUDE.md", "kind": "line_cap", "uncontinued": 0}}],
        )

        # 2b. Continuing to EOF ("Showing lines 801-1200 of 1200") clears pending state silently
        ev_line_eof = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="prg-t1-line",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="read_file",
            file_path=str(self.repo / "CLAUDE.md"),
            read_range={"start_line": 801, "end_line": 1200},
            tool_response="Showing lines 801-1200 of 1200\n801: # Tail",
        )
        v_line_eof = partial_read_guard.evaluate(ev_line_eof, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_line_eof.context, "")
        self.assertEqual(v_line_eof.telemetry, [])

        # 3. Tier 1 generic markers ([... 400 more lines], Output truncated)
        for marker in ("content\n[... 400 more lines]", "Output truncated after 500 lines"):
            with self.subTest(marker=marker):
                ev_gen = CanonicalEvent(
                    harness="gemini-cli",
                    event="post_tool_use",
                    session_id="prg-t1-gen",
                    cwd=str(self.repo),
                    capability="file_read",
                    native_tool="read_file",
                    file_path=str(self.repo / ".claude" / "rules" / "delegation.md"),
                    tool_response=marker,
                )
                v_gen = partial_read_guard.evaluate(ev_gen, self._ctx("gemini-cli"), self._cfg())
                self.assertEqual(v_gen.action, "allow")
                self.assertEqual(v_gen.mode, "observe")
                self.assertIn("delegation.md", v_gen.context)
                self.assertEqual(v_gen.telemetry[0]["d"]["kind"], "marker")

        # 4. Negative control: rule prose mentioning "Partial read" (like aitools-bootstrap.md)
        #    MUST NOT false-positive when the file itself was read completely!
        ev_bootstrap_prose = CanonicalEvent(
            harness="cursor",
            event="post_tool_use",
            session_id="prg-t1-neg",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="Read",
            file_path=str(self.repo / "shared" / "antigravity" / "rules" / "aitools-bootstrap.md"),
            tool_response=(
                "# aitools Bootstrap (v1.0)\n"
                "Skipping, skimming, or stopping at `Partial read` violates this rule.\n"
                "On `Partial read`, continue via `ByteOffset`/`StartLine` to EOF.\n"
            ),
        )
        v_neg = partial_read_guard.evaluate(ev_bootstrap_prose, ctx, self._cfg())
        self.assertEqual(v_neg.context, "")
        self.assertEqual(v_neg.telemetry, [])

    def test_tier2_antigravity_disk_byte_cap_line_cap_and_exact_boundaries(self) -> None:
        ctx = self._ctx("antigravity")
        rules_dir = self.repo / ".claude" / "rules"
        rules_dir.mkdir(parents=True)

        # 1. Byte-cap (> 46,080 B within 100 lines)
        big_bytes = rules_dir / "big-bytes.md"
        big_bytes.write_text(("x" * 599 + "\n") * 100, encoding="utf-8")  # 60,000 bytes, 100 lines
        v_b = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-t2-1",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(big_bytes),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_b.action, "allow")
        self.assertEqual(v_b.mode, "observe")
        self.assertIn("ByteOffset=46080", v_b.context)
        self.assertEqual(v_b.telemetry[0]["d"]["kind"], "byte_cap")
        self.assertEqual(v_b.telemetry[0]["d"]["uncontinued"], 0)

        # Continuing with ByteOffset=46080 covers remaining 13,920 bytes -> silent allow & clears state!
        v_b2 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-t2-1",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(big_bytes),
                read_range={"byte_offset": 46080},
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_b2.context, "")
        self.assertEqual(v_b2.telemetry, [])

        # 2. Line-cap (950 short lines = ~9,500 B < 46,080 B, > 800 lines)
        big_lines = rules_dir / "big-lines.md"
        big_lines.write_text("line text\n" * 950, encoding="utf-8")
        v_l = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-t2-2",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(big_lines),
            ),
            ctx,
            self._cfg(),
        )
        self.assertIn("StartLine=801", v_l.context)
        self.assertEqual(v_l.telemetry[0]["d"]["kind"], "line_cap")

        # Continuing with StartLine=801 finishes lines 801..950 -> silent allow & clears state!
        v_l2 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-t2-2",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(big_lines),
                read_range={"start_line": 801},
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_l2.context, "")
        self.assertEqual(v_l2.telemetry, [])

        # 3. Exact boundary: 800 lines & <= 46,080 B, and 46,080 B exactly -> NOT truncated!
        exact_lines = rules_dir / "exact-800.md"
        exact_lines.write_text("ok\n" * 800, encoding="utf-8")
        v_el = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-t2-3",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(exact_lines),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_el.context, "")
        self.assertEqual(v_el.telemetry, [])

        exact_bytes = rules_dir / "exact-46080.md"
        exact_bytes.write_bytes(b"a" * 46080)
        v_eb = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-t2-3",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(exact_bytes),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_eb.context, "")
        self.assertEqual(v_eb.telemetry, [])

    def test_skips_binary_files_targeted_slices_and_non_mandatory_files(self) -> None:
        ctx = self._ctx("antigravity")
        rules_dir = self.repo / ".claude" / "rules"
        rules_dir.mkdir(parents=True)

        # 1. Binary extension (even if large and named inside brief) & NUL-byte file
        img_file = self.repo / "diagram.png"
        img_file.write_bytes(b"\x89PNG\r\n\x1a\n" + (b"x" * 60000))
        nul_md = rules_dir / "corrupt-bin.md"
        nul_md.write_bytes(b"header\x00" + (b"y" * 60000))
        for bin_path in (img_file, nul_md):
            with self.subTest(binary=bin_path.name):
                v = partial_read_guard.evaluate(
                    CanonicalEvent(
                        harness="antigravity",
                        event="post_tool_use",
                        session_id="prg-bin",
                        cwd=str(self.repo),
                        capability="file_read",
                        native_tool="read_file",
                        file_path=str(bin_path),
                    ),
                    ctx,
                    self._cfg(),
                )
                self.assertEqual(v.context, "")
                self.assertEqual(v.telemetry, [])

        # 2. Intentional targeted StartLine..EndLine slice (both Tier 2 and Tier 1) -> NOT truncated!
        long_rule = rules_dir / "long-rule.md"
        long_rule.write_text("rule line\n" * 1000, encoding="utf-8")
        v_slice_t2 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-slice",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(long_rule),
                read_range={"start_line": 10, "end_line": 60},
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_slice_t2.context, "")
        self.assertEqual(v_slice_t2.telemetry, [])

        v_slice_t1 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="cursor",
                event="post_tool_use",
                session_id="prg-slice",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="Read",
                file_path=str(long_rule),
                read_range={"start_line": 10, "end_line": 60},
                tool_response="Showing lines 10-60 of 1000\n10: rule line",
            ),
            self._ctx("cursor"),
            self._cfg(),
        )
        self.assertEqual(v_slice_t1.context, "")
        self.assertEqual(v_slice_t1.telemetry, [])

        # 3. Non-mandatory ordinary source code & backup rule files -> NEVER warn
        src_file = self.repo / "src" / "app.py"
        src_file.parent.mkdir(parents=True)
        src_file.write_text("x = 1\n" * 1200, encoding="utf-8")
        bak_rule = rules_dir / "old.md.bak.2026-12-01"
        bak_rule.write_text("bak\n" * 1200, encoding="utf-8")
        for skip_path in (src_file, bak_rule):
            with self.subTest(non_mandatory=skip_path.name):
                v = partial_read_guard.evaluate(
                    CanonicalEvent(
                        harness="antigravity",
                        event="post_tool_use",
                        session_id="prg-skip",
                        cwd=str(self.repo),
                        capability="file_read",
                        native_tool="read_file",
                        file_path=str(skip_path),
                    ),
                    ctx,
                    self._cfg(),
                )
                self.assertEqual(v.context, "")
                self.assertEqual(v.telemetry, [])

    def test_mandatory_scope_includes_governance_and_active_brief_read_in_full(self) -> None:
        ctx = self._ctx("antigravity")
        docs_dir = self.repo / "docs"
        docs_dir.mkdir(parents=True)
        must_read = docs_dir / "spec-must.md"
        must_read.write_text("spec line\n" * 950, encoding="utf-8")
        orient_doc = docs_dir / "orient-only.md"
        orient_doc.write_text("orient line\n" * 950, encoding="utf-8")
        fm_doc = docs_dir / "frontmatter-only.md"
        fm_doc.write_text("fm line\n" * 950, encoding="utf-8")

        brief = self.session_dir / "M1-demo-brief.md"
        brief.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: docs/spec-must.md — read in full\n"
            "abcd-RC002: docs/orient-only.md — develop understanding for orientation and reference\n"
            "abcd-RC003: docs/frontmatter-only.md — read frontmatter only\n",
            encoding="utf-8",
        )

        # Brief-listed `read in full` doc IS mandatory -> warns!
        v_must = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-brief-1",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(must_read),
            ),
            ctx,
            self._cfg(),
        )
        self.assertIn("spec-must.md", v_must.context)
        self.assertIn("StartLine=801", v_must.context)

        # `develop understanding` and `read frontmatter only` docs are NOT mandatory -> silent!
        for doc in (orient_doc, fm_doc):
            with self.subTest(excluded=doc.name):
                v_ex = partial_read_guard.evaluate(
                    CanonicalEvent(
                        harness="antigravity",
                        event="post_tool_use",
                        session_id="prg-brief-2",
                        cwd=str(self.repo),
                        capability="file_read",
                        native_tool="read_file",
                        file_path=str(doc),
                    ),
                    ctx,
                    self._cfg(),
                )
                self.assertEqual(v_ex.context, "")
                self.assertEqual(v_ex.telemetry, [])

    def test_stateful_uncontinued_tracking_mid_chunk_update_warn_once_and_clear(self) -> None:
        ctx = self._ctx("antigravity")
        sid = "prg-state-flow"
        skill_dir = self.repo / "shared" / "skills" / "big"
        skill_dir.mkdir(parents=True)
        skill = skill_dir / "SKILL.md"
        # 110,000 bytes across 220 lines (3 byte chunks: 0..46080, 46080..92160, 92160..110000)
        skill.write_text(("a" * 499 + "\n") * 220, encoding="utf-8")
        other_src = self.repo / "main.py"
        other_src.write_text("print('hi')\n", encoding="utf-8")
        third_src = self.repo / "util.py"
        third_src.write_text("print('ok')\n", encoding="utf-8")

        # Step 1: initial truncated read -> recorded with next_byte_offset=46080, uncontinued=0
        v1 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id=sid,
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(skill),
            ),
            ctx,
            self._cfg(),
        )
        self.assertIn("ByteOffset=46080", v1.context)
        self.assertEqual(v1.telemetry[0]["d"]["uncontinued"], 0)

        # Step 2: mid-chunk continuation (ByteOffset=46080) -> updates next_byte_offset=92160, NOT uncontinued!
        v2 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id=sid,
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(skill),
                read_range={"byte_offset": 46080},
            ),
            ctx,
            self._cfg(),
        )
        self.assertIn("ByteOffset=92160", v2.context)
        self.assertNotIn("Uncontinued", v2.context)
        self.assertEqual(v2.telemetry[0]["d"]["uncontinued"], 0)

        # Step 3: move on to different (even non-mandatory!) file main.py -> warns ONCE with uncontinued=1!
        v3 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id=sid,
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(other_src),
            ),
            ctx,
            self._cfg(),
        )
        self.assertIn("Uncontinued", v3.context)
        self.assertIn("big/SKILL.md", v3.context)
        self.assertIn("ByteOffset=92160", v3.context)
        self.assertEqual(
            v3.telemetry,
            [{"type": "hook_warn", "src": "prg", "d": {"file": "big/SKILL.md", "kind": "byte_cap", "uncontinued": 1}}],
        )

        # Step 4: read another different file util.py -> silent (warned_uncontinued already True!)
        v4 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id=sid,
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(third_src),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v4.context, "")
        self.assertEqual(v4.telemetry, [])

        # Step 5: return and finish SKILL.md (ByteOffset=92160 -> EOF) -> clears pending silently!
        v5 = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id=sid,
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(skill),
                read_range={"byte_offset": 92160},
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v5.context, "")
        self.assertEqual(v5.telemetry, [])

    def test_path_walk_cwd_anchoring_symlinks_loops_and_observe_only_invariant(self) -> None:
        ctx = self._ctx("antigravity")
        rules_dir = self.repo / ".claude" / "rules"
        rules_dir.mkdir(parents=True)
        real_rule = rules_dir / "long.md"
        real_rule.write_text("line\n" * 950, encoding="utf-8")

        # 1. Relative path anchors strictly to event.cwd (never os.getcwd()), and mode="enforce" stays observe-only!
        other_dir = self.tmp_path / "other-cwd"
        other_dir.mkdir()
        orig_cwd = os.getcwd()
        try:
            os.chdir(other_dir)
            v_rel = partial_read_guard.evaluate(
                CanonicalEvent(
                    harness="antigravity",
                    event="post_tool_use",
                    session_id="prg-rel",
                    cwd=str(self.repo),
                    capability="file_read",
                    native_tool="read_file",
                    file_path=".claude/rules/long.md",
                ),
                ctx,
                self._cfg(mode="enforce"),
            )
        finally:
            os.chdir(orig_cwd)
        self.assertEqual(v_rel.action, "allow")
        self.assertEqual(v_rel.mode, "observe")
        self.assertIn("StartLine=801", v_rel.context)

        # 2. Symlink to mandatory file caught; symlink loop fails closed safely
        sym_link = self.repo / "alias-notes.txt"
        loop_a = self.repo / "loop-a.md"
        loop_b = self.repo / "loop-b.md"
        try:
            sym_link.symlink_to(real_rule)
            loop_a.symlink_to(loop_b)
            loop_b.symlink_to(loop_a)
        except OSError:
            if os.name == "nt":
                self.skipTest("symlinks require privilege on this Windows host")
            raise

        v_sym = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-sym",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(sym_link),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_sym.action, "allow")
        self.assertIn("long.md", v_sym.context)

        v_loop = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-loop",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(loop_a),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_loop.action, "allow")
        self.assertEqual(v_loop.context, "")
        self.assertEqual(v_loop.telemetry, [])

        # 3. tool_error skips silently
        v_err = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-err",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(real_rule),
                tool_error="ENOENT",
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_err.context, "")
        self.assertEqual(v_err.telemetry, [])

        # 4. Oversized targeted slice (> 800 lines) STILL catches truncation;
        #    targeted slice reaching EOF (StartLine=801..950) clears pending state!
        v_overslice = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-overslice",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(real_rule),
                read_range={"start_line": 1, "end_line": 950},
            ),
            ctx,
            self._cfg(),
        )
        self.assertIn("StartLine=801", v_overslice.context)

        v_eof_slice = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-overslice",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(real_rule),
                read_range={"start_line": 801, "end_line": 950},
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_eof_slice.context, "")
        self.assertEqual(v_eof_slice.telemetry, [])

        # After EOF slice cleared pending, reading another file must stay silent
        other = self.repo / "other.py"
        other.write_text("pass\n", encoding="utf-8")
        v_after_clear = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-overslice",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(other),
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_after_clear.context, "")
        self.assertEqual(v_after_clear.telemetry, [])

        # 5. Symlink chain > 40 hops fails closed safely
        chain_dir = self.repo / "chain"
        chain_dir.mkdir()
        prev_target = str(real_rule)
        for idx in range(41):
            hop = chain_dir / f"hop{idx}.md"
            hop.symlink_to(prev_target)
            prev_target = hop.name
        v_chain = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-chain",
                cwd=str(chain_dir),
                capability="file_read",
                native_tool="read_file",
                file_path="hop40.md",
            ),
            ctx,
            self._cfg(),
        )
        self.assertEqual(v_chain.context, "")
        self.assertEqual(v_chain.telemetry, [])

        # 6. Unsafe/unwritable state dir fails open gracefully (still emits stateless truncation hint)
        bad_tmp = self.tmp_path / "bad-tmp-file"
        bad_tmp.write_text("not a dir", encoding="utf-8")
        v_failopen = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-failopen",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(real_rule),
            ),
            ctx,
            {"mode": "observe", "tmp_root": bad_tmp},
        )
        self.assertEqual(v_failopen.action, "allow")
        self.assertEqual(v_failopen.mode, "observe")
        self.assertIn("StartLine=801", v_failopen.context)

    def test_e2e_dispatch_across_antigravity_cursor_grok_and_gemini(self) -> None:
        rules_dir = self.repo / ".claude" / "rules"
        rules_dir.mkdir(parents=True)
        big_rule = rules_dir / "policy.md"
        big_rule.write_text("policy line\n" * 900, encoding="utf-8")
        iso_env = {
            "TMPDIR": str(self.state_tmp),
            "TEMP": str(self.state_tmp),
            "TMP": str(self.state_tmp),
        }

        # 1. Antigravity: PostToolUse(read_file) -> {} + queued pending context -> PreInvocation drains injectSteps
        agy_sid = "prg-e2e-agy"
        rc1, out1, err1 = _run_dispatch(
            harness="antigravity",
            native_event="PostToolUse",
            group="file_read",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {
                    "id": "tc-read-1",
                    "name": "read_file",
                    "args": {"Path": str(big_rule)},
                },
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc1, 0)
        self.assertEqual(err1, "")
        self.assertEqual(json.loads(out1), {})

        rc2, out2, err2 = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={
                "conversationId": agy_sid,
                "workspacePaths": [str(self.repo)],
                "invocationNum": 1,
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc2, 0)
        self.assertEqual(err2, "")
        drained = json.loads(out2)["injectSteps"][0]["systemMessage"]["systemMessage"]
        self.assertIn("policy.md", drained)
        self.assertIn("StartLine=801", drained)

        # 2. Cursor: postToolUse(Read) with tool_output -> additional_context
        rc_c, out_c, err_c = _run_dispatch(
            harness="cursor",
            native_event="postToolUse",
            group="file_read",
            payload={
                "conversation_id": "prg-e2e-cur",
                "cwd": str(self.repo),
                "tool_name": "Read",
                "tool_input": {"file_path": str(big_rule)},
                "tool_output": "Showing lines 1-800 of 900\nline 1",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_c, 0)
        self.assertEqual(err_c, "")
        cur_parsed = json.loads(out_c)
        self.assertIn("offset=801", cur_parsed["additional_context"])

        # 3. Grok TUI: PostToolUse(read_file) -> hookSpecificOutput.additionalContext
        rc_g, out_g, err_g = _run_dispatch(
            harness="grok-tui",
            native_event="PostToolUse",
            payload={
                "hookEventName": "PostToolUse",
                "sessionId": "prg-e2e-grok",
                "workspaceRoot": str(self.repo),
                "toolName": "read_file",
                "toolInput": {"target_file": str(big_rule)},
                "toolOutput": "Showing lines 1-800 of 900\nline 1",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_g, 0)
        self.assertEqual(err_g, "")
        grok_parsed = json.loads(out_g)
        self.assertIn("offset=801", grok_parsed["hookSpecificOutput"]["additionalContext"])

        # 4. Gemini CLI: AfterTool(read_file) -> Golden Rule single-line JSON, empty stderr
        rc_m, out_m, err_m = _run_dispatch(
            harness="gemini-cli",
            native_event="AfterTool",
            group="file_read",
            payload={
                "session_id": "prg-e2e-gem",
                "cwd": str(self.repo),
                "tool_name": "read_file",
                "tool_input": {"file_path": str(big_rule)},
                "tool_response": "Showing lines 1-800 of 900\nline 1",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_m, 0)
        self.assertEqual(err_m, "")
        self.assertNotIn("\n", out_m[:-1])
        gem_parsed = json.loads(out_m)
        self.assertEqual(gem_parsed["hookSpecificOutput"]["hookEventName"], "AfterTool")
        self.assertIn("offset=801", gem_parsed["hookSpecificOutput"]["additionalContext"])

    def test_remediation_offset_limit_tier1_envelope_labels_parallel_and_brief_dashes(self) -> None:
        """Important #1-#4, #6 & Minor #7: offset/limit, Tier 1 envelope, labels, parallel Antigravity, brief dashes."""
        from ait_hooks.adapters.cursor import CursorAdapter
        from ait_hooks.adapters.gemini_cli import GeminiCliAdapter
        from ait_hooks.adapters.grok_tui import GrokTuiAdapter

        # 1. Important #2: offset/limit normalized in BOTH Tier 1 (bounded slice silent) and Tier 2 (continuation clears)
        claude_md = self.repo / "CLAUDE.md"
        claude_md.write_text("\n".join(f"line {i}" for i in range(1, 1001)) + "\n", encoding="utf-8")

        ev_t1_slice = CursorAdapter().parse_input(
            {
                "conversation_id": "prg-rem-offset-1",
                "cwd": str(self.repo),
                "tool_name": "Read",
                "tool_input": {"file_path": str(claude_md), "offset": 10, "limit": 20},
                "tool_response": "Showing lines 10-29 of 1000\n10: line 10\n",
            },
            "postToolUse",
            {},
        )
        v_t1_slice = partial_read_guard.evaluate(ev_t1_slice, self._ctx("cursor"), self._cfg())
        self.assertFalse(v_t1_slice.metadata["truncated"])
        self.assertEqual(v_t1_slice.context, "")
        self.assertEqual(v_t1_slice.telemetry, [])

        # Tier 2: first read truncated at line 800, then continuation with offset=801, limit=400 clears pending!
        v_t2_first = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="cursor",
                event="post_tool_use",
                session_id="prg-rem-offset-2",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="Read",
                file_path=str(claude_md),
            ),
            self._ctx("cursor"),
            self._cfg(),
        )
        self.assertTrue(v_t2_first.metadata["truncated"])
        self.assertIn("offset=801", v_t2_first.context)
        self.assertNotIn("StartLine=801", v_t2_first.context)

        v_t2_cont = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="cursor",
                event="post_tool_use",
                session_id="prg-rem-offset-2",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="Read",
                file_path=str(claude_md),
                read_range={"offset": 801, "limit": 400},
            ),
            self._ctx("cursor"),
            self._cfg(),
        )
        self.assertFalse(v_t2_cont.metadata["truncated"])
        self.assertEqual(v_t2_cont.context, "")
        self.assertEqual(v_t2_cont.telemetry, [])

        # 2. Important #1 E2E: > 8 KB string response with footer marker & dict response with trailing note/truncated
        big_resp = "".join(f"{i}: " + ("x" * 60) + "\n" for i in range(1, 200)) + "\n[... 800 more lines]\n"
        ev_big_str = CursorAdapter().parse_input(
            {
                "conversation_id": "prg-rem-footer-1",
                "cwd": str(self.repo),
                "tool_name": "Read",
                "tool_input": {"file_path": str(claude_md)},
                "tool_response": big_resp,
            },
            "postToolUse",
            {},
        )
        v_big_str = partial_read_guard.evaluate(ev_big_str, self._ctx("cursor"), self._cfg())
        self.assertTrue(v_big_str.metadata["truncated"])
        self.assertIn("CLAUDE.md", v_big_str.context)

        ev_big_dict = GeminiCliAdapter().parse_input(
            {
                "session_id": "prg-rem-footer-2",
                "cwd": str(self.repo),
                "tool_name": "read_file",
                "tool_input": {"file_path": str(claude_md)},
                "tool_response": {"content": "A" * 5000, "note": "Output truncated"},
            },
            "AfterTool",
            {},
        )
        v_big_dict = partial_read_guard.evaluate(ev_big_dict, self._ctx("gemini-cli"), self._cfg())
        self.assertTrue(v_big_dict.metadata["truncated"])
        self.assertIn("CLAUDE.md", v_big_dict.context)

        ev_bool_dict = GeminiCliAdapter().parse_input(
            {
                "session_id": "prg-rem-footer-3",
                "cwd": str(self.repo),
                "tool_name": "read_file",
                "tool_input": {"file_path": str(claude_md)},
                "tool_response": {"content": "1: hello\n", "truncated": True},
            },
            "AfterTool",
            {},
        )
        v_bool_dict = partial_read_guard.evaluate(ev_bool_dict, self._ctx("gemini-cli"), self._cfg())
        self.assertTrue(v_bool_dict.metadata["truncated"])

        # 3. Important #3: Tier 1 numbered body prose quoting truncation limits MUST NOT false-positive
        short_brief = self.repo / "M1-cap-brief.md"
        short_brief.write_text(
            "# Mission Brief\n"
            "Operational learning:\n"
            "- read_file has byte-cap (`Partial read ... truncated at the 46080-byte limit`).\n",
            encoding="utf-8",
        )
        ev_brief_prose = CursorAdapter().parse_input(
            {
                "conversation_id": "prg-rem-prose-1",
                "cwd": str(self.repo),
                "tool_name": "Read",
                "tool_input": {"file_path": str(short_brief)},
                "tool_response": (
                    "Showing lines 1-3 of 3\n"
                    "1: # Mission Brief\n"
                    "2: Operational learning:\n"
                    "3: - read_file has byte-cap (`Partial read ... truncated at the 46080-byte limit`).\n"
                ),
            },
            "postToolUse",
            {},
        )
        v_brief_prose = partial_read_guard.evaluate(ev_brief_prose, self._ctx("cursor"), self._cfg())
        self.assertFalse(v_brief_prose.metadata["truncated"])
        self.assertEqual(v_brief_prose.context, "")
        self.assertEqual(v_brief_prose.telemetry, [])

        short_rule = self.repo / ".claude" / "rules" / "read-cap.md"
        short_rule.parent.mkdir(parents=True, exist_ok=True)
        short_rule.write_text("Note: tool output is truncated after 800 lines.\n", encoding="utf-8")
        ev_rule_prose = GrokTuiAdapter().parse_input(
            {
                "sessionId": "prg-rem-prose-2",
                "cwd": str(self.repo),
                "toolName": "read_file",
                "toolInput": {"target_file": str(short_rule)},
                "tool_response": "1: Note: tool output is truncated after 800 lines.\n",
            },
            "PostToolUse",
            {},
        )
        v_rule_prose = partial_read_guard.evaluate(ev_rule_prose, self._ctx("grok-tui"), self._cfg())
        self.assertFalse(v_rule_prose.metadata["truncated"])
        self.assertEqual(v_rule_prose.context, "")
        self.assertEqual(v_rule_prose.telemetry, [])

        # 4. Important #4: disambiguated labels + same-turn parallel Antigravity reads defer uncontinued
        del_skill = self.repo / "shared" / "skills" / "delegate" / "SKILL.md"
        del_skill.parent.mkdir(parents=True, exist_ok=True)
        del_skill.write_bytes(b"a" * 50_000)
        scr_skill = self.repo / "shared" / "skills" / "scratch" / "SKILL.md"
        scr_skill.parent.mkdir(parents=True, exist_ok=True)
        scr_skill.write_bytes(b"b" * 1_000)
        next_file = self.repo / "next.py"
        next_file.write_text("pass\n", encoding="utf-8")

        # 4a. Same stepIdx suppresses premature uncontinued and preserves warned_uncontinued=False
        v_step_a = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-rem-step",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(del_skill),
                raw={"stepIdx": 7},
            ),
            self._ctx("antigravity"),
            self._cfg(),
        )
        self.assertIn("delegate/SKILL.md", v_step_a.context)

        v_step_b = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-rem-step",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(scr_skill),
                raw={"stepIdx": 7},
            ),
            self._ctx("antigravity"),
            self._cfg(),
        )
        self.assertEqual(v_step_b.context, "")
        self.assertEqual(v_step_b.telemetry, [])
        self.assertEqual(v_step_b.metadata["uncontinued"], [])

        # On next turn (stepIdx=8), reading another file fires uncontinued ONCE with disambiguated labels
        v_step_c = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-rem-step",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(scr_skill),
                raw={"stepIdx": 8},
            ),
            self._ctx("antigravity"),
            self._cfg(),
        )
        self.assertIn("delegate/SKILL.md was not finished before reading scratch/SKILL.md", v_step_c.context)
        self.assertEqual(v_step_c.telemetry[0]["d"]["uncontinued"], 1)
        self.assertEqual(v_step_c.telemetry[0]["d"]["file"], "delegate/SKILL.md")

        # 4b. E2E Antigravity parallel dispatch: undrained .pending-context.jsonl defers uncontinued until PreInvocation drains
        iso_env = {
            "TMPDIR": str(self.state_tmp),
            "TEMP": str(self.state_tmp),
            "TMP": str(self.state_tmp),
        }
        par_sid = "prg-rem-e2e-par"
        rc_p1, _, _ = _run_dispatch(
            harness="antigravity",
            native_event="PostToolUse",
            group="file_read",
            payload={
                "conversationId": par_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {"id": "tc-1", "name": "read_file", "args": {"Path": str(del_skill)}},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_p1, 0)

        rc_p2, _, _ = _run_dispatch(
            harness="antigravity",
            native_event="PostToolUse",
            group="file_read",
            payload={
                "conversationId": par_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {"id": "tc-2", "name": "read_file", "args": {"Path": str(scr_skill)}},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_p2, 0)

        # Drain at PreInvocation: MUST contain ONLY the immediate truncation notice (NO premature Uncontinued!)
        rc_drain1, out_drain1, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={"conversationId": par_sid, "workspacePaths": [str(self.repo)], "invocationNum": 1},
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_drain1, 0)
        msg_drain1 = json.loads(out_drain1)["injectSteps"][0]["systemMessage"]["systemMessage"]
        self.assertIn("delegate/SKILL.md", msg_drain1)
        self.assertNotIn("Uncontinued", msg_drain1)

        # Now on the NEXT turn (after PreInvocation drained), reading next.py triggers Uncontinued!
        rc_p3, _, _ = _run_dispatch(
            harness="antigravity",
            native_event="PostToolUse",
            group="file_read",
            payload={
                "conversationId": par_sid,
                "workspacePaths": [str(self.repo)],
                "toolCall": {"id": "tc-3", "name": "read_file", "args": {"Path": str(next_file)}},
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_p3, 0)
        rc_drain2, out_drain2, _ = _run_dispatch(
            harness="antigravity",
            native_event="PreInvocation",
            payload={"conversationId": par_sid, "workspacePaths": [str(self.repo)], "invocationNum": 2},
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env=iso_env,
        )
        self.assertEqual(rc_drain2, 0)
        msg_drain2 = json.loads(out_drain2)["injectSteps"][0]["systemMessage"]["systemMessage"]
        self.assertIn("Uncontinued", msg_drain2)
        self.assertIn("delegate/SKILL.md was not finished before reading next.py", msg_drain2)

        # 5. Important #6 in partial_read_guard: brief RC line with ' - ' in instruction marks file mandatory
        dash_doc = self.repo / "docs" / "dash-spec.md"
        dash_doc.parent.mkdir(parents=True, exist_ok=True)
        dash_doc.write_text("line\n" * 900, encoding="utf-8")
        dash_brief = self.session_dir / "M9-dash-brief.md"
        dash_brief.write_text(
            "# Brief\n\n## required-context\n"
            "abcd-RC001: docs/dash-spec.md — read in full (sections 1 - 3)\n",
            encoding="utf-8",
        )
        v_dash_doc = partial_read_guard.evaluate(
            CanonicalEvent(
                harness="antigravity",
                event="post_tool_use",
                session_id="prg-rem-dash-doc",
                cwd=str(self.repo),
                capability="file_read",
                native_tool="read_file",
                file_path=str(dash_doc),
            ),
            self._ctx("antigravity"),
            self._cfg(),
        )
        self.assertTrue(v_dash_doc.metadata["truncated"])
        self.assertIn("docs/dash-spec.md", v_dash_doc.context)
        self.assertIn("StartLine=801", v_dash_doc.context)


if __name__ == "__main__":
    unittest.main()
