#!/usr/bin/env python3
"""test-ait-hooks-guards.py -- unit & E2E tests for Task 8 universal guard hooks.

Purpose: Verify Task 8 of plans/harness-agnostic-hooks/implementation-plan.md
(v1.2) with 100% strangler-fig parity and cross-platform Windows/POSIX safety:
- standing_order_guard.py: all 13 checks, exemptions (pwsh/powershell/perl
  semicolons, Incident #82 single-line read-only sed -n, pipelines, allowlist,
  Incident #51 grep/find on Antigravity), command-only scanning (Review Focus #4
  metadata subshell immunity), per-check and hook-level observe/enforce modes,
  harness-aware tool display names, telemetry, and cross-harness dispatch.py
  wire contracts (Claude Code, Antigravity, Cursor) including pending-context
  queueing in observe mode.
- glossary_skill_guard.py: Claude Read/Grep, Grok read_file/grep, Antigravity
  read_file, and Cursor Read matching *glossary.json / *glossary.md, observe
  context + hook_warn telemetry (src: "gsg"), and silent allow on other paths
  or transcript_path.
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
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

import dispatch
from ait_hooks.hooks import glossary_skill_guard, sh_file_fixup, standing_order_guard
from ait_hooks.ir import CanonicalEvent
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


def _write_manifest(hooks_root: Path, hooks: list[dict[str, Any]]) -> None:
    hooks_root.mkdir(parents=True, exist_ok=True)
    manifest = {"schemaVersion": "2.0", "hooks": hooks}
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
    """Unit tests covering all 13 standing_order_guard checks, exemptions, and modes."""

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
            "Make separate Bash tool calls instead. For git in another repo, use "
            "'git -C /path' instead of 'cd /path && git'.",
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
        for path_str, expected_base in (
            ("/x/registries/glossary.json", "glossary.json"),
            ("/x/reference/glossary.md", "glossary.md"),
            ("C:\\repos\\aitools\\registries\\glossary.json", "glossary.json"),
        ):
            with self.subTest(path=path_str):
                ev = CanonicalEvent(
                    harness="claude-code",
                    event="pre_tool_use",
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
        for path_str in ("/x/registries/tool-ops.json", "/x/shared/hooks/glossary-skill-guard.sh", ""):
            with self.subTest(path=path_str):
                ev = CanonicalEvent(
                    harness="claude-code",
                    event="pre_tool_use",
                    capability="file_read",
                    native_tool="Read",
                    file_path=path_str,
                )
                verdict = glossary_skill_guard.evaluate(ev, ctx, {})
                self.assertEqual(verdict.action, "allow")
                self.assertEqual(verdict.context, "")
                self.assertEqual(verdict.telemetry, [])

    def test_cross_harness_dispatch_claude_grok_antigravity_cursor(self) -> None:
        # 1. Claude Code Read (file_path) & Grep (path)
        for tool, key, target in (
            ("Read", "file_path", "/x/registries/glossary.json"),
            ("Read", "file_path", "/x/reference/glossary.md"),
            ("Grep", "path", "/x/registries/glossary.json"),
            # 2. Grok Build compat: read_file (target_file) & grep (path)
            ("read_file", "target_file", "/x/registries/glossary.json"),
            ("grep", "path", "/x/reference/glossary.md"),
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


if __name__ == "__main__":
    unittest.main()
