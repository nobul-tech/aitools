#!/usr/bin/env python3
"""test-ait-hooks-tier2.py -- unit and integration tests for Tier-2 harness adapters.

Intent:
    Purpose: Verify Hooks Wave 4 Task 15 of
    `plans/harness-agnostic-hooks/implementation-plan.md` (v1.2) across all
    three Tier-2 harnesses (`grok-tui`, `codex`, `gemini-cli`): native ingress
    parsing (PR #205 Grok fields, Codex `apply_patch` `.sh` path extraction,
    Gemini CLI tools & `GEMINI_PROJECT_DIR` fallback), native egress formatting
    with strict negative-key JSON isolation (Gemini CLI Golden Rule of Silence,
    Codex `hookSpecificOutput`/`block`, Grok TUI `decision`/`additionalContext`/
    `PreCompact`), `tool_display_name()` completeness, `generate_config()`
    invariants (Gemini millisecond timeouts, Codex `description` +
    `commandWindows` + `SessionEnd` 3s clamp, Grok multiplexed `PostToolUse`
    `matcher: ""`), opt-in `scripts/register-hooks.py` Tier-2 registration with
    `$CODEX_HOME` and `/hooks` + `/hooks-trust` `user_actions`, and end-to-end
    `dispatch.py` execution.
    Scope: Tier-2 adapters, registration, and dispatch tests only. NOT Tier-1
    adapters (`tests/hooks/test-ait-hooks-adapters.py`).
    Audience: Wave 4 Task 15 implementers, CI across macOS/Linux/Windows, and
    reviewers.

Isolation: All tests run in-memory or inside temporary directories with
isolated `HOME`/`USERPROFILE` paths. Nothing touches the real `HOME`.

Usage: python3 tests/hooks/test-ait-hooks-tier2.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
MANIFEST_PATH = HOOKS_DIR / "hooks-manifest.json"
REGISTER_SCRIPT = REPO_ROOT / "scripts" / "register-hooks.py"

if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

from ait_hooks.adapters import get_adapter, list_adapters
from ait_hooks.ir import CAPABILITIES, CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext

TIER2_FORBIDDEN_KEYS: frozenset[str] = frozenset(
    {
        "injectSteps",
        "permission",
        "additional_context",
        "followup_message",
        "user_message",
        "agent_message",
    }
)


def _assert_no_foreign_keys(
    test_case: unittest.TestCase,
    obj: Any,
    forbidden_keys: set[str] | frozenset[str] = TIER2_FORBIDDEN_KEYS,
    *,
    path: str = "$",
) -> None:
    """Recursively assert that no dict key at any depth belongs to forbidden_keys."""
    if isinstance(obj, dict):
        for key, value in obj.items():
            key_path = f"{path}.{key}"
            if key in forbidden_keys:
                test_case.fail(
                    f"Foreign harness key {key!r} found at {key_path} in JSON payload: {obj!r}"
                )
            _assert_no_foreign_keys(test_case, value, forbidden_keys, path=key_path)
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            _assert_no_foreign_keys(test_case, item, forbidden_keys, path=f"{path}[{idx}]")


def _make_ctx(root: Path, harness: str) -> RuntimeContext:
    home = root / "home"
    aitools_dir = home / ".aitools"
    return RuntimeContext(
        harness=harness,
        home=home,
        hooks_root=aitools_dir / "hooks",
        bin_root=aitools_dir / "bin",
        logs_root=aitools_dir / "logs",
        project_root=root / "repo",
        session_dir=root / "repo" / ".scratch" / "session-tier2-1",
    )


def _stage_hooks_root(dest_hooks: Path) -> None:
    dest_hooks.mkdir(parents=True, exist_ok=True)
    shutil.copy2(HOOKS_DIR / "dispatch.py", dest_hooks / "dispatch.py")
    shutil.copy2(MANIFEST_PATH, dest_hooks / "hooks-manifest.json")
    shutil.copytree(HOOKS_DIR / "ait_hooks", dest_hooks / "ait_hooks")
    legacy_src = HOOKS_DIR / "legacy"
    if legacy_src.is_dir():
        shutil.copytree(legacy_src, dest_hooks / "legacy")


def _clean_env(
    test_home: Path,
    *,
    path_val: str = "",
    extra: dict[str, str] | None = None,
) -> dict[str, str]:
    env: dict[str, str] = {
        "HOME": str(test_home),
        "USERPROFILE": str(test_home),
        "PATH": path_val,
    }
    if os.name == "nt":
        for key in ("SYSTEMROOT", "WINDIR", "COMSPEC", "PATHEXT", "TEMP", "TMP"):
            val = os.environ.get(key)
            if val:
                env[key] = val
    if extra:
        env.update(extra)
    return env


def _run_register(
    args: list[str],
    test_home: Path,
    *,
    path_val: str = "",
    extra_env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    cmd = [sys.executable, str(REGISTER_SCRIPT), *args]
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        env=_clean_env(test_home, path_val=path_val, extra=extra_env),
        timeout=30,
        check=False,
    )


class TestGeminiCliAdapter(unittest.TestCase):
    """Unit tests for GeminiCliAdapter (`gemini-cli`)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-t2-gem-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.adapter = get_adapter("gemini-cli")
        self.ctx = _make_ctx(self.root, "gemini-cli")

    def test_registered_and_tool_display_names(self) -> None:
        self.assertEqual(self.adapter.harness_id, "gemini-cli")
        self.assertIn("gemini-cli", list_adapters())
        for cap in CAPABILITIES:
            name = self.adapter.tool_display_name(cap)  # type: ignore[arg-type]
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"Empty display name for capability {cap!r}")
        self.assertEqual(self.adapter.tool_display_name("shell"), "run_shell_command")
        self.assertEqual(self.adapter.tool_display_name("file_read"), "read_file")
        self.assertIn("write_file", self.adapter.tool_display_name("file_write"))
        self.assertIn("grep_search", self.adapter.tool_display_name("file_search"))

    def test_parse_input_events_tools_and_gemini_project_dir_fallback(self) -> None:
        # BeforeTool: run_shell_command + GEMINI_PROJECT_DIR fallback
        ev_shell = self.adapter.parse_input(
            {
                "session_id": "gem-1",
                "tool_name": "run_shell_command",
                "tool_input": {"command": "git status"},
            },
            "BeforeTool",
            {"GEMINI_PROJECT_DIR": "/work/proj"},
        )
        self.assertEqual(ev_shell.harness, "gemini-cli")
        self.assertEqual(ev_shell.event, "pre_tool_use")
        self.assertEqual(ev_shell.capability, "shell")
        self.assertEqual(ev_shell.native_tool, "run_shell_command")
        self.assertEqual(ev_shell.command, "git status")
        self.assertEqual(ev_shell.cwd, "/work/proj")

        # read_file (file_path and path)
        ev_read = self.adapter.parse_input(
            {"tool_name": "read_file", "tool_input": {"file_path": "/work/a.py"}},
            "BeforeTool",
            {},
        )
        self.assertEqual(ev_read.capability, "file_read")
        self.assertEqual(ev_read.file_path, "/work/a.py")

        ev_read_path = self.adapter.parse_input(
            {"tool_name": "read_file", "tool_input": {"path": "/work/b.py"}},
            "BeforeTool",
            {},
        )
        self.assertEqual(ev_read_path.capability, "file_read")
        self.assertEqual(ev_read_path.file_path, "/work/b.py")

        # AfterTool: write_file & replace
        for tool in ("write_file", "replace"):
            ev_fw = self.adapter.parse_input(
                {"cwd": "/work", "tool_name": tool, "tool_input": {"file_path": "/work/run.sh"}},
                "AfterTool",
                {},
            )
            self.assertEqual(ev_fw.event, "post_tool_use")
            self.assertEqual(ev_fw.capability, "file_write")
            self.assertEqual(ev_fw.file_path, "/work/run.sh")

        # grep_search & glob (dir_path / path / file_path)
        ev_grep = self.adapter.parse_input(
            {"tool_name": "grep_search", "tool_input": {"dir_path": "/work/registries"}},
            "BeforeTool",
            {},
        )
        self.assertEqual(ev_grep.capability, "file_search")
        self.assertEqual(ev_grep.file_path, "/work/registries")

        ev_glob = self.adapter.parse_input(
            {"tool_name": "glob", "tool_input": {"path": "/work/shared"}},
            "BeforeTool",
            {},
        )
        self.assertEqual(ev_glob.capability, "file_search")
        self.assertEqual(ev_glob.file_path, "/work/shared")

        # mcp_* tool
        ev_mcp = self.adapter.parse_input(
            {"tool_name": "mcp_chrome_take_snapshot", "tool_input": {}},
            "BeforeTool",
            {},
        )
        self.assertEqual(ev_mcp.capability, "mcp")

        # Lifecycle events: BeforeAgent, AfterAgent, BeforeModel, AfterModel, SessionStart, SessionEnd
        ev_ba = self.adapter.parse_input({"prompt": "Run tests"}, "BeforeAgent", {})
        self.assertEqual(ev_ba.event, "prompt_submit")
        self.assertEqual(ev_ba.prompt, "Run tests")

        ev_aa = self.adapter.parse_input(
            {"stop_hook_active": True, "prompt_response": "All done."},
            "AfterAgent",
            {},
        )
        self.assertEqual(ev_aa.event, "stop")
        self.assertTrue(ev_aa.continuation_active)
        self.assertEqual(ev_aa.last_assistant_message, "All done.")

        self.assertEqual(self.adapter.parse_input({}, "BeforeModel", {}).event, "pre_model")
        self.assertEqual(self.adapter.parse_input({}, "AfterModel", {}).event, "post_model")

        ev_ss = self.adapter.parse_input({"source": "startup"}, "SessionStart", {})
        self.assertEqual(ev_ss.event, "session_start")
        self.assertEqual(ev_ss.session_source, "startup")

        self.assertEqual(self.adapter.parse_input({}, "SessionEnd", {}).event, "session_end")

    def test_format_output_golden_rule_of_silence_and_zero_foreign_keys(self) -> None:
        cases: list[tuple[CanonicalEvent, HookVerdict, dict[str, Any]]] = [
            (
                CanonicalEvent(harness="gemini-cli", event="pre_tool_use", capability="shell"),
                HookVerdict(hook_id="sog", action="deny", mode="enforce", reason="USO violation"),
                {"decision": "deny", "reason": "USO violation"},
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="pre_tool_use", capability="shell"),
                HookVerdict(hook_id="sog", action="ask", mode="enforce", reason="Confirm?"),
                {"decision": "ask", "reason": "Confirm?"},
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="pre_tool_use", capability="shell"),
                HookVerdict(
                    hook_id="sog",
                    action="deny",
                    mode="observe",
                    reason="would block",
                    context="Observe note\nwith newline",
                ),
                {
                    "hookSpecificOutput": {
                        "hookEventName": "BeforeTool",
                        "additionalContext": "Observe note\nwith newline",
                    }
                },
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="pre_tool_use", capability="shell"),
                HookVerdict(hook_id="clean", action="allow", mode="enforce"),
                {},
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="post_tool_use", capability="file_write"),
                HookVerdict(hook_id="fixup", action="allow", mode="enforce", context="Fixed CRLF"),
                {
                    "hookSpecificOutput": {
                        "hookEventName": "AfterTool",
                        "additionalContext": "Fixed CRLF",
                    }
                },
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="prompt_submit"),
                HookVerdict(hook_id="p", action="deny", mode="enforce", reason="Bad prompt"),
                {"decision": "deny", "reason": "Bad prompt"},
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="pre_model"),
                HookVerdict(hook_id="m", action="allow", mode="observe", context="Model ctx"),
                {
                    "hookSpecificOutput": {
                        "hookEventName": "BeforeModel",
                        "additionalContext": "Model ctx",
                    }
                },
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="post_model"),
                HookVerdict(hook_id="pm", action="allow", mode="observe", context="Post ctx"),
                {
                    "hookSpecificOutput": {
                        "hookEventName": "AfterModel",
                        "additionalContext": "Post ctx",
                    }
                },
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="session_start"),
                HookVerdict(hook_id="ss", action="allow", mode="enforce", context="Scratch ready"),
                {
                    "hookSpecificOutput": {
                        "hookEventName": "SessionStart",
                        "additionalContext": "Scratch ready",
                    }
                },
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="stop", continuation_active=False),
                HookVerdict(
                    hook_id="cmd",
                    action="continue",
                    mode="enforce",
                    reason="Pending commander directive",
                ),
                {"decision": "deny", "reason": "Pending commander directive"},
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="stop", continuation_active=True),
                HookVerdict(
                    hook_id="cmd",
                    action="continue",
                    mode="enforce",
                    reason="Should not loop",
                ),
                {},
            ),
            (
                CanonicalEvent(harness="gemini-cli", event="session_end"),
                HookVerdict(hook_id="se", action="allow", mode="enforce"),
                {},
            ),
        ]

        for ev, verdict, expected in cases:
            rc, out, err = self.adapter.format_output(verdict, ev, self.ctx)
            self.assertEqual(rc, 0, f"Expected exit 0 for {ev.event}/{verdict.action}")
            self.assertEqual(err, "", f"Golden Rule of Silence violated (non-empty stderr) for {ev.event}")
            self.assertTrue(out.endswith("\n"), f"stdout must be newline-terminated: {out!r}")
            self.assertNotIn("\n", out[:-1], f"stdout must be strictly single-line JSON: {out!r}")
            parsed = json.loads(out)
            self.assertEqual(parsed, expected, f"Mismatch on {ev.event}/{verdict.action}")
            _assert_no_foreign_keys(self, parsed)

    def test_generate_config_converts_timeouts_to_milliseconds(self) -> None:
        synthetic_manifest: dict[str, Any] = {
            "capabilities": {
                "shell": {"gemini-cli": "run_shell_command"},
                "file_write": {"gemini-cli": "write_file|replace"},
            },
            "hooks": [
                {
                    "id": "shell-check",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "event": "pre_tool_use",
                    "group": "shell",
                    "capabilities": ["shell"],
                    "harnesses": ["gemini-cli"],
                    "timeout_sec": 10,
                },
                {
                    "id": "default-timeout-hook",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "session_start",
                    "capabilities": [],
                    "harnesses": ["gemini-cli"],
                },
                {
                    "id": "fixup-check",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "event": "post_tool_use",
                    "group": "file_write",
                    "capabilities": ["file_write"],
                    "harnesses": ["gemini-cli"],
                    "timeout_sec": 15,
                },
            ],
        }

        cfg = self.adapter.generate_config(
            synthetic_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertIn("hooks", cfg)
        hooks = cfg["hooks"]

        # 10s -> 10000ms
        before_tool = hooks["BeforeTool"]
        self.assertEqual(len(before_tool), 1)
        self.assertEqual(before_tool[0]["matcher"], "run_shell_command")
        self.assertEqual(before_tool[0]["hooks"][0]["timeout"], 10000)
        self.assertIn("--harness gemini-cli --event BeforeTool --group shell", before_tool[0]["hooks"][0]["command"])

        # Default 60s -> 60000ms
        ss = hooks["SessionStart"]
        self.assertEqual(ss[0]["hooks"][0]["timeout"], 60000)

        # 15s -> 15000ms
        after_tool = hooks["AfterTool"]
        self.assertEqual(after_tool[0]["matcher"], "write_file|replace")
        self.assertEqual(after_tool[0]["hooks"][0]["timeout"], 15000)

        # Verify against the real repo hooks-manifest.json as well
        real_manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        real_cfg = self.adapter.generate_config(
            real_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "linux",
        )
        for ev_name in ("SessionStart", "SessionEnd", "BeforeTool", "AfterTool", "AfterAgent"):
            self.assertIn(ev_name, real_cfg["hooks"], f"Missing Gemini CLI event {ev_name}")
            for grp in real_cfg["hooks"][ev_name]:
                for handler in grp["hooks"]:
                    self.assertGreaterEqual(handler["timeout"], 10000)
                    self.assertEqual(handler["timeout"] % 1000, 0)

    def test_generate_config_rejects_bool_timeout(self) -> None:
        manifest: dict[str, Any] = {
            "hooks": [
                {
                    "id": "bool-true",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "g-true",
                    "harnesses": ["gemini-cli"],
                    "timeout_sec": True,
                },
                {
                    "id": "bool-false",
                    "module": "ait_hooks.hooks.session_end_cleanup",
                    "event": "session_end",
                    "group": "g-false",
                    "harnesses": ["gemini-cli"],
                    "timeout_sec": False,
                },
            ]
        }
        cfg = self.adapter.generate_config(
            manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertEqual(cfg["hooks"]["SessionStart"][0]["hooks"][0]["timeout"], 60000)
        self.assertEqual(cfg["hooks"]["SessionEnd"][0]["hooks"][0]["timeout"], 60000)

    def test_parse_input_tool_response_read_range_and_after_tool_read_config(self) -> None:
        ev = self.adapter.parse_input(
            {
                "session_id": "gem-prg",
                "cwd": "/work",
                "tool_name": "read_file",
                "tool_input": {"file_path": "/work/SKILL.md", "offset": 1, "limit": 800},
                "tool_response": {"output": "Showing lines 1-800 of 1200"},
            },
            "AfterTool",
            {},
        )
        self.assertEqual(ev.event, "post_tool_use")
        self.assertEqual(ev.capability, "file_read")
        self.assertIn("Showing lines 1-800 of 1200", ev.tool_response)
        self.assertEqual(ev.read_range, {"offset": 1, "limit": 800})

        real_manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        real_cfg = self.adapter.generate_config(
            real_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "linux",
        )
        after_tool = real_cfg["hooks"]["AfterTool"]
        read_groups = [g for g in after_tool if g.get("matcher") == "read_file"]
        self.assertEqual(len(read_groups), 1)
        self.assertEqual(read_groups[0]["hooks"][0]["timeout"], 10000)
        self.assertIn("--group file_read", read_groups[0]["hooks"][0]["command"])


class TestCodexAdapter(unittest.TestCase):
    """Unit tests for CodexAdapter (`codex`)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-t2-codex-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.adapter = get_adapter("codex")
        self.ctx = _make_ctx(self.root, "codex")

    def test_registered_and_tool_display_names(self) -> None:
        self.assertEqual(self.adapter.harness_id, "codex")
        self.assertIn("codex", list_adapters())
        for cap in CAPABILITIES:
            name = self.adapter.tool_display_name(cap)  # type: ignore[arg-type]
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"Empty display name for capability {cap!r}")
        self.assertEqual(self.adapter.tool_display_name("shell"), "Bash")
        self.assertEqual(self.adapter.tool_display_name("file_write"), "apply_patch")
        self.assertEqual(self.adapter.tool_display_name("subagent"), "spawn_agent")

    def test_parse_input_bash_subagent_mcp_and_events(self) -> None:
        ev_sh = self.adapter.parse_input(
            {
                "session_id": "cx-1",
                "cwd": "/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "git status"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_sh.harness, "codex")
        self.assertEqual(ev_sh.event, "pre_tool_use")
        self.assertEqual(ev_sh.capability, "shell")
        self.assertEqual(ev_sh.command, "git status")

        for tool, p_key, t_key in (
            ("spawn_agent", "prompt", "subagent_type"),
            ("Agent", "message", "agent_type"),
            ("spawn_agent", "task", "agent_type"),
        ):
            ev_sub = self.adapter.parse_input(
                {
                    "tool_name": tool,
                    "tool_input": {p_key: "audit code", t_key: "worker"},
                },
                "PreToolUse",
                {},
            )
            self.assertEqual(ev_sub.capability, "subagent")
            self.assertEqual(ev_sub.prompt, "audit code")
            self.assertEqual(ev_sub.subagent_type, "worker")

        ev_mcp = self.adapter.parse_input(
            {"tool_name": "mcp__github__list_prs", "tool_input": {}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_mcp.capability, "mcp")

        ev_pm = self.adapter.parse_input({"prompt": "hi"}, "PreModelRequest", {})
        self.assertEqual(ev_pm.event, "pre_model")
        self.assertEqual(ev_pm.prompt, "hi")

        ev_ups = self.adapter.parse_input({"prompt": "hello"}, "UserPromptSubmit", {})
        self.assertEqual(ev_ups.event, "prompt_submit")
        self.assertEqual(ev_ups.prompt, "hello")

        ev_stop = self.adapter.parse_input({"stop_hook_active": True}, "Stop", {})
        self.assertEqual(ev_stop.event, "stop")
        self.assertTrue(ev_stop.continuation_active)

    def test_parse_input_apply_patch_sh_extraction_matrix(self) -> None:
        cases: list[tuple[str, str, str]] = [
            (
                "update_file",
                "*** Begin Patch\n*** Update File: scripts/deploy.sh\n@@\n-echo a\n+echo b\n*** End Patch\n",
                "scripts/deploy.sh",
            ),
            (
                "add_file",
                "*** Begin Patch\n*** Add File: shared/hooks/new-helper.sh\n+#!/usr/bin/env bash\n*** End Patch\n",
                "shared/hooks/new-helper.sh",
            ),
            (
                "move_to_sh",
                "*** Begin Patch\n*** Update File: scripts/old.txt\n*** Move to: scripts/renamed.sh\n@@\n+echo ok\n*** End Patch\n",
                "scripts/renamed.sh",
            ),
            (
                "move_away_from_sh",
                "*** Begin Patch\n*** Update File: scripts/old.sh\n*** Move to: scripts/renamed.txt\n@@\n+hello\n*** End Patch\n",
                "scripts/renamed.txt",
            ),
            (
                "unified_diff_plus_b",
                "diff --git a/scripts/check.sh b/scripts/check.sh\n--- a/scripts/check.sh\n+++ b/scripts/check.sh\n@@ -1 +1 @@\n-a\n+b\n",
                "scripts/check.sh",
            ),
            (
                "delete_only_ignored",
                "*** Begin Patch\n*** Delete File: scripts/obsolete.sh\n*** End Patch\n",
                "",
            ),
            (
                "delete_plus_add_prefers_kept_sh",
                "*** Begin Patch\n*** Delete File: scripts/old.sh\n*** Add File: scripts/fresh.sh\n+#!/bin/sh\n*** End Patch\n",
                "scripts/fresh.sh",
            ),
            (
                "multi_file_prefers_sh",
                "*** Begin Patch\n*** Update File: README.md\n@@\n+note\n*** Update File: scripts/setup-demo.sh\n@@\n+echo hi\n*** End Patch\n",
                "scripts/setup-demo.sh",
            ),
            (
                "spaces_in_path",
                "*** Begin Patch\n*** Update File: scripts/my helper script.sh\n@@\n+echo hi\n*** End Patch\n",
                "scripts/my helper script.sh",
            ),
            (
                "quoted_unified_diff_spaces",
                '--- "a/scripts/my helper script.sh"\n+++ "b/scripts/my helper script.sh"\n@@ -1 +1 @@\n+x\n',
                "scripts/my helper script.sh",
            ),
            (
                "shell_wrapped_heredoc",
                "apply_patch <<'EOF'\n*** Begin Patch\n*** Update File: scripts/wrapped tool.sh\n@@\n+echo ok\n*** End Patch\nEOF\n",
                "scripts/wrapped tool.sh",
            ),
            (
                "begin_patch_ignores_unified_plus_in_body",
                "*** Begin Patch\n*** Update File: README.md\n@@\n+++ b/scripts/fake.sh\n*** End Patch\n",
                "README.md",
            ),
            (
                "begin_patch_delete_ignores_unified_plus_in_body",
                "*** Begin Patch\n*** Delete File: scripts/obsolete.sh\n+++ b/scripts/fake.sh\n*** End Patch\n",
                "",
            ),
            (
                "unified_diff_mentioning_begin_patch_in_hunk",
                "diff --git a/scripts/check.sh b/scripts/check.sh\n--- a/scripts/check.sh\n+++ b/scripts/check.sh\n@@ -1 +1 @@\n+echo '*** Begin Patch'\n",
                "scripts/check.sh",
            ),
            (
                "unified_diff_context_line_begin_patch",
                "diff --git a/scripts/real.sh b/scripts/real.sh\n--- a/scripts/real.sh\n+++ b/scripts/real.sh\n@@ -1 +1 @@\n *** Begin Patch\n+echo ok\n",
                "scripts/real.sh",
            ),
        ]

        for label, patch_cmd, expected_path in cases:
            with self.subTest(case=label):
                ev = self.adapter.parse_input(
                    {
                        "session_id": "cx-patch",
                        "cwd": "/repo",
                        "tool_name": "apply_patch",
                        "tool_input": {"command": patch_cmd},
                    },
                    "PostToolUse",
                    {},
                )
                self.assertEqual(ev.event, "post_tool_use")
                self.assertEqual(ev.capability, "file_write")
                self.assertEqual(ev.file_path, expected_path)

    def test_format_output_zero_foreign_keys_across_all_events(self) -> None:
        ev_pre = CanonicalEvent(harness="codex", event="pre_tool_use", capability="shell")

        # PreToolUse deny default -> exit 2 + stderr
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="sog", action="deny", mode="enforce", reason="Blocked &&"),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 2)
        self.assertEqual(out, "")
        self.assertIn("Blocked &&", err)

        # PreToolUse deny permission_decision -> exit 0 + JSON, zero foreign keys
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="guard",
                action="deny",
                mode="enforce",
                reason="Denied",
                metadata={"claude_style": "permission_decision"},
            ),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed = json.loads(out)
        self.assertEqual(parsed["hookSpecificOutput"]["permissionDecision"], "deny")
        _assert_no_foreign_keys(self, parsed)

        # Observe context across PreToolUse, PostToolUse, UserPromptSubmit, PreModelRequest, SessionStart
        for ev_type, native_name in (
            ("pre_tool_use", "PreToolUse"),
            ("post_tool_use", "PostToolUse"),
            ("prompt_submit", "UserPromptSubmit"),
            ("pre_model", "PreModelRequest"),
            ("session_start", "SessionStart"),
        ):
            ev = CanonicalEvent(harness="codex", event=ev_type)  # type: ignore[arg-type]
            rc, out, err = self.adapter.format_output(
                HookVerdict(hook_id="h", action="allow", mode="observe", context="Hello Codex"),
                ev,
                self.ctx,
            )
            self.assertEqual(rc, 0)
            parsed = json.loads(out)
            self.assertEqual(parsed["hookSpecificOutput"]["hookEventName"], native_name)
            self.assertEqual(parsed["hookSpecificOutput"]["additionalContext"], "Hello Codex")
            _assert_no_foreign_keys(self, parsed)

        # Stop continue -> block JSON with zero foreign keys
        ev_stop = CanonicalEvent(harness="codex", event="stop", continuation_active=False)
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="cmd", action="continue", mode="enforce", reason="Keep going"),
            ev_stop,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_stop = json.loads(out)
        self.assertEqual(parsed_stop, {"decision": "block", "reason": "Keep going"})
        _assert_no_foreign_keys(self, parsed_stop)

        # SessionEnd -> silent exit 0
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="se", action="allow", mode="enforce"),
            CanonicalEvent(harness="codex", event="session_end"),
            self.ctx,
        )
        self.assertEqual((rc, out, err), (0, "", ""))

    def test_generate_config_description_command_windows_and_session_end_clamp(self) -> None:
        real_manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        cfg = self.adapter.generate_config(
            real_manifest,
            Path(r"C:\Users\Alice Smith\.aitools\hooks"),
            r"C:\Program Files\Python312\python.exe",
            "windows",
        )
        self.assertIn("description", cfg)
        self.assertIsInstance(cfg["description"], str)
        self.assertTrue(cfg["description"].strip())
        self.assertIn("hooks", cfg)

        hooks = cfg["hooks"]
        for ev_name in (
            "SessionStart",
            "SessionEnd",
            "SubagentStart",
            "PreCompact",
            "PostCompact",
            "PreToolUse",
            "PostToolUse",
            "Stop",
        ):
            self.assertIn(ev_name, hooks, f"Missing Codex event {ev_name}")

        self.assertIn("apply_patch|Edit|Write", [g["matcher"] for g in hooks["PostToolUse"]])
        self.assertIn("spawn_agent|Agent|Task", [g["matcher"] for g in hooks["PreToolUse"]])

        # Verify every handler has both POSIX `command` and Windows `commandWindows` (properly quoted)
        for ev_name, groups in hooks.items():
            for grp in groups:
                for handler in grp["hooks"]:
                    self.assertIn("command", handler)
                    self.assertIn("commandWindows", handler)
                    self.assertNotIn("\\", handler["command"])
                    self.assertIn("\\", handler["commandWindows"])
                    self.assertTrue(
                        handler["commandWindows"].startswith('"C:\\Program Files\\Python312\\python.exe" '),
                        f"Expected quoted Python path with spaces in commandWindows: {handler['commandWindows']!r}",
                    )
                    self.assertIn(
                        '"C:\\Users\\Alice Smith\\.aitools\\hooks\\dispatch.py"',
                        handler["commandWindows"],
                    )
                    if ev_name == "SessionEnd":
                        self.assertLessEqual(
                            handler["timeout"],
                            3,
                            f"Codex SessionEnd timeout must be clamped <= 3s, got {handler['timeout']}",
                        )
                    elif ev_name == "SessionStart":
                        expected_timeout = 15 if grp.get("matcher") == "compact" else 30
                        self.assertEqual(handler["timeout"], expected_timeout)

    def test_generate_config_rejects_bool_timeout(self) -> None:
        manifest: dict[str, Any] = {
            "hooks": [
                {
                    "id": "bool-true",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "g-true",
                    "harnesses": ["codex"],
                    "timeout_sec": True,
                },
                {
                    "id": "bool-false",
                    "module": "ait_hooks.hooks.stop_check",
                    "event": "stop",
                    "group": "g-false",
                    "harnesses": ["codex"],
                    "timeout_sec": False,
                },
            ]
        }
        cfg = self.adapter.generate_config(
            manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertEqual(cfg["hooks"]["SessionStart"][0]["hooks"][0]["timeout"], 60)
        self.assertEqual(cfg["hooks"]["Stop"][0]["hooks"][0]["timeout"], 60)

    def test_parse_input_extracts_tool_response_and_read_range(self) -> None:
        ev = self.adapter.parse_input(
            {
                "session_id": "cx-prg",
                "cwd": "/repo",
                "tool_name": "read_file",
                "tool_input": {"file_path": "/repo/SKILL.md", "offset": 1, "limit": 500},
                "tool_output": "Output truncated",
            },
            "PostToolUse",
            {},
        )
        self.assertEqual(ev.capability, "file_read")
        self.assertEqual(ev.file_path, "/repo/SKILL.md")
        self.assertEqual(ev.tool_response, "Output truncated")
        self.assertEqual(ev.read_range, {"offset": 1, "limit": 500})


class TestGrokTuiAdapter(unittest.TestCase):
    """Unit tests for GrokTuiAdapter (`grok-tui`)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-t2-grok-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.adapter = get_adapter("grok-tui")
        self.ctx = _make_ctx(self.root, "grok-tui")

    def test_registered_and_tool_display_names(self) -> None:
        self.assertEqual(self.adapter.harness_id, "grok-tui")
        self.assertIn("grok-tui", list_adapters())
        for cap in CAPABILITIES:
            name = self.adapter.tool_display_name(cap)  # type: ignore[arg-type]
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"Empty display name for capability {cap!r}")
        self.assertEqual(self.adapter.tool_display_name("shell"), "Bash")
        self.assertEqual(self.adapter.tool_display_name("file_read"), "read_file")
        self.assertEqual(self.adapter.tool_display_name("subagent"), "spawn_subagent")
        self.assertEqual(self.adapter.tool_display_name("workflow"), "Execute")

    def test_parse_input_pr205_camel_and_snake_fields_and_b5(self) -> None:
        # camelCase toolName/toolInput/sessionId/workspaceRoot/transcriptPath/toolUseId
        ev_read = self.adapter.parse_input(
            {
                "hookEventName": "PreToolUse",
                "sessionId": "grok-s1",
                "workspaceRoot": "/repo/ws",
                "transcriptPath": "/grok/t.jsonl",
                "toolUseId": "tu-1",
                "toolName": "read_file",
                "toolInput": {"target_file": "/repo/ws/registries/glossary.json"},
                "subagentType": None,
            },
            "PreToolUse",
            {"GROK_SESSION_ID": "env-fallback"},
        )
        self.assertEqual(ev_read.harness, "grok-tui")
        self.assertEqual(ev_read.event, "pre_tool_use")
        self.assertEqual(ev_read.session_id, "grok-s1")
        self.assertEqual(ev_read.cwd, "/repo/ws")
        self.assertEqual(ev_read.transcript_path, "/grok/t.jsonl")
        self.assertEqual(ev_read.tool_use_id, "tu-1")
        self.assertEqual(ev_read.capability, "file_read")
        self.assertEqual(ev_read.file_path, "/repo/ws/registries/glossary.json")
        self.assertEqual(ev_read.subagent_context_type, "")  # B-5: null -> ""

        # GROK_SESSION_ID fallback & B-3 non-hijack from nested toolInput.session_id
        ev_env = self.adapter.parse_input(
            {
                "toolName": "Bash",
                "toolInput": {"command": "git status", "session_id": "nested-hijack"},
                "subagentType": "",
            },
            "PreToolUse",
            {"GROK_SESSION_ID": "env-sid"},
        )
        self.assertEqual(ev_env.session_id, "env-sid")
        self.assertEqual(ev_env.capability, "shell")
        self.assertEqual(ev_env.command, "git status")
        self.assertEqual(ev_env.subagent_context_type, "")  # B-5: "" -> ""

        # write / search_replace / grep / spawn_subagent / Execute
        for tool in ("write", "search_replace"):
            ev_fw = self.adapter.parse_input(
                {"toolName": tool, "toolInput": {"path": "scripts/x.sh"}, "subagentType": "Explore"},
                "PostToolUse",
                {},
            )
            self.assertEqual(ev_fw.event, "post_tool_use")
            self.assertEqual(ev_fw.capability, "file_write")
            self.assertEqual(ev_fw.file_path, "scripts/x.sh")
            self.assertEqual(ev_fw.subagent_context_type, "Explore")

        ev_grep = self.adapter.parse_input(
            {"tool_name": "grep", "tool_input": {"path": "/repo/registries"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_grep.capability, "file_search")
        self.assertEqual(ev_grep.file_path, "/repo/registries")

        ev_spawn = self.adapter.parse_input(
            {
                "toolName": "spawn_subagent",
                "toolInput": {"prompt": "Read brief", "subagentType": "worker"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_spawn.capability, "subagent")
        self.assertEqual(ev_spawn.prompt, "Read brief")
        self.assertEqual(ev_spawn.subagent_type, "worker")

        ev_exec = self.adapter.parse_input(
            {"toolName": "Execute", "toolInput": {"code": "host.agent({prompt: 'hi'})"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_exec.capability, "workflow")
        self.assertEqual(ev_exec.workflow_script, "host.agent({prompt: 'hi'})")

        # PreCompact / PostCompact source -> compact_trigger
        ev_pc = self.adapter.parse_input({"source": "manual"}, "PreCompact", {})
        self.assertEqual(ev_pc.event, "pre_compact")
        self.assertEqual(ev_pc.compact_trigger, "manual")

        ev_postc = self.adapter.parse_input({"source": "auto"}, "PostCompact", {})
        self.assertEqual(ev_postc.event, "post_compact")
        self.assertEqual(ev_postc.compact_trigger, "auto")

        # Stop: reason + lastAssistantMessage
        ev_stop = self.adapter.parse_input(
            {
                "sessionId": "grok-s2",
                "reason": "end_turn",
                "lastAssistantMessage": "Final summary.",
            },
            "Stop",
            {},
        )
        self.assertEqual(ev_stop.event, "stop")
        self.assertEqual(ev_stop.stop_reason, "end_turn")
        self.assertEqual(ev_stop.last_assistant_message, "Final summary.")

    def test_format_output_channels_and_zero_foreign_keys(self) -> None:
        ev_pre = CanonicalEvent(harness="grok-tui", event="pre_tool_use", capability="shell")

        # PreToolUse deny -> {"decision":"deny","reason":...}
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="sog", action="deny", mode="enforce", reason="No && allowed"),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_deny = json.loads(out)
        self.assertEqual(parsed_deny, {"decision": "deny", "reason": "No && allowed"})
        _assert_no_foreign_keys(self, parsed_deny)

        # PostToolUse additionalContext capped at 10,000 chars
        ev_post = CanonicalEvent(harness="grok-tui", event="post_tool_use", capability="file_write")
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="ssl", action="allow", mode="observe", context="A" * 12_345),
            ev_post,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_post = json.loads(out)
        self.assertEqual(parsed_post["hookSpecificOutput"]["hookEventName"], "PostToolUse")
        self.assertEqual(len(parsed_post["hookSpecificOutput"]["additionalContext"]), 10_000)
        _assert_no_foreign_keys(self, parsed_post)

        # PreCompact plain stdout <= 1,500 chars
        ev_pc = CanonicalEvent(harness="grok-tui", event="pre_compact", compact_trigger="manual")
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="chf", action="allow", mode="enforce", context="Keep handoff\n" + ("B" * 2000)),
            ev_pc,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertLessEqual(len(out), 1_500)
        self.assertTrue(out.startswith("Keep handoff"))

        # SessionStart startup (plain stdout) and compact (JSON additionalContext)
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="ss", action="allow", mode="enforce", context="Scratch dir ready"),
            CanonicalEvent(harness="grok-tui", event="session_start", session_source="startup"),
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertIn("Scratch dir ready", out)

        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="chf", action="allow", mode="enforce", context="Compacted note"),
            CanonicalEvent(harness="grok-tui", event="session_start", session_source="compact"),
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_ssc = json.loads(out)
        self.assertEqual(parsed_ssc["hookSpecificOutput"]["hookEventName"], "SessionStart")
        self.assertEqual(parsed_ssc["hookSpecificOutput"]["additionalContext"], "Compacted note")
        _assert_no_foreign_keys(self, parsed_ssc)

        # Stop continue -> exit 2 + stderr reason (and silent when continuation_active)
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="cmd", action="continue", mode="enforce", reason="Address directive"),
            CanonicalEvent(harness="grok-tui", event="stop", continuation_active=False),
            self.ctx,
        )
        self.assertEqual(rc, 2)
        self.assertIn("Address directive", err)

        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="cmd", action="continue", mode="enforce", reason="No loop"),
            CanonicalEvent(harness="grok-tui", event="stop", continuation_active=True),
            self.ctx,
        )
        self.assertEqual((rc, out, err), (0, "", ""))

    def test_generate_config_multiplexed_post_tool_use_and_events(self) -> None:
        real_manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        cfg = self.adapter.generate_config(
            real_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertIn("hooks", cfg)
        hooks = cfg["hooks"]

        for ev_name in ("SessionStart", "PreCompact", "PostCompact", "PreToolUse", "PostToolUse", "SessionEnd", "Stop"):
            self.assertIn(ev_name, hooks, f"Missing Grok TUI event {ev_name}")

        # PostToolUse MUST be multiplexed into ONE matcher="" handler with NO --group / --hook
        post_groups = hooks["PostToolUse"]
        self.assertEqual(
            len(post_groups),
            1,
            f"Expected single multiplexed PostToolUse handler for grok-tui, got: {post_groups!r}",
        )
        self.assertEqual(post_groups[0]["matcher"], "")
        self.assertEqual(len(post_groups[0]["hooks"]), 1)
        post_cmd = post_groups[0]["hooks"][0]["command"]
        self.assertIn("--harness grok-tui --event PostToolUse", post_cmd)
        self.assertNotIn("--group", post_cmd)
        self.assertNotIn("--hook", post_cmd)

        # PreToolUse preserves Workflow|Execute
        pre_matchers = [g["matcher"] for g in hooks["PreToolUse"]]
        self.assertIn("Workflow|Execute", pre_matchers)

        # Manifest with ONLY non-empty PostToolUse matcher should keep its matcher and --group
        write_only_manifest: dict[str, Any] = {
            "capabilities": {"file_write": {"grok-tui": "write|search_replace"}},
            "hooks": [
                {
                    "id": "sh-file-fixup",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "event": "post_tool_use",
                    "group": "file_write",
                    "capabilities": ["file_write"],
                    "harnesses": ["grok-tui"],
                    "timeout_sec": 15,
                }
            ],
        }
        wo_cfg = self.adapter.generate_config(
            write_only_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        wo_post = wo_cfg["hooks"]["PostToolUse"]
        self.assertEqual(len(wo_post), 1)
        self.assertEqual(wo_post[0]["matcher"], "write|search_replace")
        self.assertIn("--group file_write", wo_post[0]["hooks"][0]["command"])

    def test_generate_config_rejects_bool_timeout(self) -> None:
        manifest: dict[str, Any] = {
            "hooks": [
                {
                    "id": "bool-true",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "g-true",
                    "harnesses": ["grok-tui"],
                    "timeout_sec": True,
                },
                {
                    "id": "bool-false",
                    "module": "ait_hooks.hooks.stop_check",
                    "event": "stop",
                    "group": "g-false",
                    "harnesses": ["grok-tui"],
                    "timeout_sec": False,
                },
            ]
        }
        cfg = self.adapter.generate_config(
            manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertEqual(cfg["hooks"]["SessionStart"][0]["hooks"][0]["timeout"], 60)
        self.assertEqual(cfg["hooks"]["Stop"][0]["hooks"][0]["timeout"], 60)

    def test_parse_input_tool_response_and_read_range(self) -> None:
        ev = self.adapter.parse_input(
            {
                "hookEventName": "PostToolUse",
                "sessionId": "grok-prg",
                "workspaceRoot": "/repo",
                "toolName": "read_file",
                "toolInput": {
                    "target_file": "/repo/SKILL.md",
                    "startLine": 1,
                    "endLine": 800,
                },
                "toolOutput": "Showing lines 1-800 of 1500",
            },
            "PostToolUse",
            {},
        )
        self.assertEqual(ev.event, "post_tool_use")
        self.assertEqual(ev.capability, "file_read")
        self.assertEqual(ev.tool_response, "Showing lines 1-800 of 1500")
        self.assertEqual(ev.read_range, {"start_line": 1, "end_line": 800})


class TestTier2RegistrationAndDispatch(unittest.TestCase):
    """Integration tests for register-hooks.py Tier-2 support and end-to-end dispatch.py."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-t2-reg-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir(parents=True)
        self.hooks_root = self.home / ".aitools" / "hooks"
        _stage_hooks_root(self.hooks_root)
        self.python_exe = os.path.abspath(sys.executable)

    def test_tier2_harnesses_never_auto_enabled(self) -> None:
        # Even when ~/.grok, ~/.codex, and ~/.gemini directories exist, --harnesses auto
        # must NEVER register any Tier-2 harness.
        (self.home / ".grok").mkdir(parents=True)
        (self.home / ".codex").mkdir(parents=True)
        (self.home / ".gemini").mkdir(parents=True)

        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "auto"],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        summary = json.loads(proc.stdout)

        for t2 in ("grok-tui", "codex", "gemini-cli"):
            self.assertNotIn(t2, summary["harnesses"])
            self.assertNotIn(t2, summary["added"])
        self.assertFalse((self.home / ".grok" / "hooks" / "aitools.json").exists())
        self.assertFalse((self.home / ".codex" / "hooks.json").exists())
        self.assertFalse((self.home / ".gemini" / "settings.json").exists())

    def test_register_codex_honors_codex_home_preserves_user_hooks_and_emits_trust_action(self) -> None:
        codex_home = self.root / "custom-codex-home"
        codex_home.mkdir(parents=True)
        codex_cfg_path = codex_home / "hooks.json"

        # Seed existing user config with user description, user hook (with commandWindows),
        # and an old aitools commandWindows-only hook to verify merge replacement.
        codex_cfg_path.write_text(
            json.dumps(
                {
                    "description": "My custom Codex hooks",
                    "customTopKey": True,
                    "hooks": {
                        "PreToolUse": [
                            {
                                "matcher": "Bash",
                                "hooks": [
                                    {
                                        "type": "command",
                                        "command": "echo my-codex-user-hook",
                                        "commandWindows": "cmd /c echo my-codex-user-hook",
                                    },
                                    {
                                        "type": "command",
                                        "commandWindows": r'C:\Python312\python.exe "C:\old\.aitools\hooks\dispatch.py" --harness codex --event PreToolUse',
                                    },
                                ],
                            }
                        ]
                    },
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

        proc1 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "codex"],
            self.home,
            extra_env={"CODEX_HOME": str(codex_home)},
        )
        self.assertEqual(proc1.returncode, 0, f"stderr={proc1.stderr}\nstdout={proc1.stdout}")
        sum1 = json.loads(proc1.stdout)
        self.assertIn("codex", sum1["updated"])
        self.assertEqual(Path(sum1["harnesses"]["codex"]["config_path"]).resolve(), codex_cfg_path.resolve())
        self.assertTrue(
            any("/hooks" in act for act in sum1["user_actions"]),
            f"Expected /hooks trust review reminder in user_actions, got: {sum1['user_actions']!r}",
        )
        self.assertFalse((self.home / ".codex" / "hooks.json").exists())

        merged = json.loads(codex_cfg_path.read_text(encoding="utf-8"))
        self.assertEqual(merged["description"], "My custom Codex hooks")
        self.assertTrue(merged["customTopKey"])

        pre_handlers = [h for g in merged["hooks"]["PreToolUse"] for h in g["hooks"]]
        self.assertTrue(
            any(
                h.get("command") == "echo my-codex-user-hook"
                and h.get("commandWindows") == "cmd /c echo my-codex-user-hook"
                for h in pre_handlers
            ),
            "User hook with commandWindows must be preserved untouched",
        )
        self.assertFalse(
            any("/old/" in (h.get("commandWindows") or "").replace("\\", "/") for h in pre_handlers),
            "Old aitools commandWindows handler must be replaced during merge",
        )
        self.assertTrue(
            all(
                "commandWindows" in h
                for g in merged["hooks"]["SessionEnd"]
                for h in g["hooks"]
            )
        )
        self.assertTrue(
            all(
                h["timeout"] <= 3
                for g in merged["hooks"]["SessionEnd"]
                for h in g["hooks"]
            )
        )

        # Second run -> idempotent verified, no new user_actions
        proc2 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "codex"],
            self.home,
            extra_env={"CODEX_HOME": str(codex_home)},
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        sum2 = json.loads(proc2.stdout)
        self.assertIn("codex", sum2["verified"])
        self.assertEqual(sum2["user_actions"], [])

        # Without CODEX_HOME -> creates default ~/.codex/hooks.json with generated description
        proc3 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "codex"],
            self.home,
        )
        self.assertEqual(proc3.returncode, 0, f"stderr={proc3.stderr}\nstdout={proc3.stdout}")
        sum3 = json.loads(proc3.stdout)
        self.assertIn("codex", sum3["added"])
        default_codex = self.home / ".codex" / "hooks.json"
        self.assertTrue(default_codex.is_file())
        default_data = json.loads(default_codex.read_text(encoding="utf-8"))
        self.assertIn("description", default_data)
        self.assertTrue(any("/hooks" in act for act in sum3["user_actions"]))

    def test_register_grok_tui_writes_aitools_json_and_emits_hooks_trust_action(self) -> None:
        proc1 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "grok-tui"],
            self.home,
        )
        self.assertEqual(proc1.returncode, 0, f"stderr={proc1.stderr}\nstdout={proc1.stdout}")
        sum1 = json.loads(proc1.stdout)
        self.assertIn("grok-tui", sum1["added"])
        self.assertTrue(
            any("/hooks-trust" in act for act in sum1["user_actions"]),
            f"Expected /hooks-trust reminder in user_actions, got: {sum1['user_actions']!r}",
        )

        grok_path = self.home / ".grok" / "hooks" / "aitools.json"
        self.assertTrue(grok_path.is_file())
        grok_cfg = json.loads(grok_path.read_text(encoding="utf-8"))
        self.assertEqual(len(grok_cfg["hooks"]["PostToolUse"]), 1)
        self.assertEqual(grok_cfg["hooks"]["PostToolUse"][0]["matcher"], "")

        # Idempotent re-run -> verified, no user_actions
        proc2 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "grok-tui"],
            self.home,
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        sum2 = json.loads(proc2.stdout)
        self.assertIn("grok-tui", sum2["verified"])
        self.assertEqual(sum2["user_actions"], [])

    def test_register_gemini_cli_preserves_user_keys_and_writes_ms_timeouts(self) -> None:
        gem_dir = self.home / ".gemini"
        gem_dir.mkdir(parents=True)
        gem_path = gem_dir / "settings.json"
        gem_path.write_text(
            json.dumps(
                {
                    "theme": "Default",
                    "selectedAuthType": "oauth-personal",
                    "hooks": {
                        "BeforeTool": [
                            {
                                "matcher": "run_shell_command",
                                "hooks": [{"type": "command", "command": "echo user-gemini-hook", "timeout": 5000}],
                            }
                        ]
                    },
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

        proc1 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "gemini-cli"],
            self.home,
        )
        self.assertEqual(proc1.returncode, 0, f"stderr={proc1.stderr}\nstdout={proc1.stdout}")
        sum1 = json.loads(proc1.stdout)
        self.assertIn("gemini-cli", sum1["updated"])

        merged = json.loads(gem_path.read_text(encoding="utf-8"))
        self.assertEqual(merged["theme"], "Default")
        self.assertEqual(merged["selectedAuthType"], "oauth-personal")
        before_handlers = [h for g in merged["hooks"]["BeforeTool"] for h in g["hooks"]]
        self.assertTrue(any(h.get("command") == "echo user-gemini-hook" for h in before_handlers))
        dispatch_handlers = [h for h in before_handlers if "dispatch.py" in h.get("command", "")]
        self.assertTrue(dispatch_handlers)
        for h in dispatch_handlers:
            self.assertEqual(h["timeout"], 10000)

        # Idempotent re-run
        proc2 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "gemini-cli"],
            self.home,
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        sum2 = json.loads(proc2.stdout)
        self.assertIn("gemini-cli", sum2["verified"])

    def test_end_to_end_dispatch_all_three_tier2_harnesses(self) -> None:
        iso_tmp = self.root / "tmp"
        iso_tmp.mkdir(parents=True, exist_ok=True)
        env = _clean_env(
            self.home,
            path_val=os.environ.get("PATH", ""),
            extra={
                "TMPDIR": str(iso_tmp),
                "TEMP": str(iso_tmp),
                "TMP": str(iso_tmp),
            },
        )
        dispatch_script = self.hooks_root / "dispatch.py"

        # 1. Gemini CLI: BeforeTool observe violation -> exit 0, empty stderr, single-line valid JSON
        gem_payload = json.dumps(
            {
                "session_id": "gem-e2e",
                "cwd": str(self.root),
                "tool_name": "run_shell_command",
                "tool_input": {"command": "git status && git log"},
            }
        )
        gem_proc = subprocess.run(
            [
                sys.executable,
                str(dispatch_script),
                "--harness",
                "gemini-cli",
                "--event",
                "BeforeTool",
                "--group",
                "shell",
                "--hooks-root",
                str(self.hooks_root),
            ],
            input=gem_payload,
            capture_output=True,
            text=True,
            env=env,
            timeout=20,
            check=False,
        )
        self.assertEqual(gem_proc.returncode, 0, f"stderr={gem_proc.stderr}")
        self.assertEqual(gem_proc.stderr, "")
        gem_stdout = gem_proc.stdout
        self.assertTrue(gem_stdout.endswith("\n"))
        self.assertNotIn("\n", gem_stdout[:-1])
        gem_parsed = json.loads(gem_stdout)
        self.assertEqual(gem_parsed["hookSpecificOutput"]["hookEventName"], "BeforeTool")
        self.assertIn("&&", gem_parsed["hookSpecificOutput"]["additionalContext"])
        _assert_no_foreign_keys(self, gem_parsed)

        # 2. Codex CLI: PostToolUse apply_patch fixes CRLF .sh file end-to-end
        repo_dir = self.root / "codex-repo"
        repo_dir.mkdir(parents=True)
        sh_file = repo_dir / "helper.sh"
        sh_file.write_bytes(b"#!/usr/bin/env bash\r\necho hi\r\n")
        if os.name != "nt":
            sh_file.chmod(0o644)

        codex_payload = json.dumps(
            {
                "session_id": "codex-e2e",
                "cwd": str(repo_dir),
                "tool_name": "apply_patch",
                "tool_input": {
                    "command": "*** Begin Patch\n*** Update File: helper.sh\n@@\n+echo hi\n*** End Patch\n"
                },
            }
        )
        codex_proc = subprocess.run(
            [
                sys.executable,
                str(dispatch_script),
                "--harness",
                "codex",
                "--event",
                "PostToolUse",
                "--group",
                "file_write",
                "--hooks-root",
                str(self.hooks_root),
            ],
            input=codex_payload,
            capture_output=True,
            text=True,
            env=env,
            timeout=20,
            check=False,
        )
        self.assertEqual(codex_proc.returncode, 0, f"stderr={codex_proc.stderr}")
        self.assertNotIn(b"\r", sh_file.read_bytes())
        if os.name != "nt":
            self.assertTrue(bool(sh_file.stat().st_mode & stat.S_IXUSR))
        codex_parsed = json.loads(codex_proc.stdout)
        self.assertIn("CRLF->LF", codex_parsed["hookSpecificOutput"]["additionalContext"])
        _assert_no_foreign_keys(self, codex_parsed)

        # 3. Grok TUI: Multiplexed PostToolUse (NO --group) runs subagent_skills_list + sh_file_fixup
        #    in ONE dispatch invocation with zero double-firing!
        skill_dir = self.home / ".claude" / "skills" / "demo-skill"
        skill_dir.mkdir(parents=True)
        (skill_dir / "SKILL.md").write_text(
            "---\nname: demo-skill\ndescription: Demo skill for Grok child\n---\nBody\n",
            encoding="utf-8",
        )
        grok_sh = repo_dir / "grok-fix.sh"
        grok_sh.write_bytes(b"#!/usr/bin/env bash\r\necho grok\r\n")
        if os.name != "nt":
            grok_sh.chmod(0o644)

        grok_payload = json.dumps(
            {
                "hookEventName": "PostToolUse",
                "sessionId": f"grok-child-e2e-{os.getpid()}",
                "workspaceRoot": str(repo_dir),
                "subagentType": "Explore",
                "toolName": "write",
                "toolInput": {"path": "grok-fix.sh"},
            }
        )
        grok_proc = subprocess.run(
            [
                sys.executable,
                str(dispatch_script),
                "--harness",
                "grok-tui",
                "--event",
                "PostToolUse",
                "--hooks-root",
                str(self.hooks_root),
            ],
            input=grok_payload,
            capture_output=True,
            text=True,
            env=env,
            timeout=20,
            check=False,
        )
        self.assertEqual(grok_proc.returncode, 0, f"stderr={grok_proc.stderr}")
        self.assertNotIn(b"\r", grok_sh.read_bytes())
        grok_parsed = json.loads(grok_proc.stdout)
        ctx_text = grok_parsed["hookSpecificOutput"]["additionalContext"]
        self.assertIn("[skills-list]", ctx_text)
        self.assertIn("demo-skill", ctx_text)
        self.assertIn("sh-file-fixup", ctx_text)
        _assert_no_foreign_keys(self, grok_parsed)

    def test_tier2_adapters_preserve_head_and_tail_in_tool_response(self) -> None:
        """Important #1: Tier-2 adapters preserve head+tail on >4 KB string and dict tool responses."""
        big_str = (
            "Showing lines 1-200 of 1000\n"
            + "".join(f"{idx}: " + ("y" * 60) + "\n" for idx in range(1, 200))
            + "\n[... 800 more lines]\n"
        )
        dict_resp = {"content": "A" * 5000, "note": "Output truncated", "truncated": True}

        for harness_id, native_ev, str_payload, dict_payload in (
            (
                "gemini-cli",
                "AfterTool",
                {
                    "session_id": "t2-gem-1",
                    "cwd": "/repo",
                    "tool_name": "read_file",
                    "tool_input": {"file_path": "/repo/CLAUDE.md"},
                    "tool_response": big_str,
                },
                {
                    "session_id": "t2-gem-2",
                    "cwd": "/repo",
                    "tool_name": "read_file",
                    "tool_input": {"file_path": "/repo/CLAUDE.md"},
                    "tool_response": dict_resp,
                },
            ),
            (
                "grok-tui",
                "PostToolUse",
                {
                    "sessionId": "t2-grok-1",
                    "workspaceRoot": "/repo",
                    "toolName": "read_file",
                    "toolInput": {"target_file": "/repo/CLAUDE.md"},
                    "toolOutput": big_str,
                },
                {
                    "sessionId": "t2-grok-2",
                    "workspaceRoot": "/repo",
                    "toolName": "read_file",
                    "toolInput": {"target_file": "/repo/CLAUDE.md"},
                    "toolOutput": dict_resp,
                },
            ),
            (
                "codex",
                "PostToolUse",
                {
                    "session_id": "t2-cx-1",
                    "cwd": "/repo",
                    "tool_name": "Read",
                    "tool_input": {"file_path": "/repo/CLAUDE.md"},
                    "tool_response": big_str,
                },
                {
                    "session_id": "t2-cx-2",
                    "cwd": "/repo",
                    "tool_name": "Read",
                    "tool_input": {"file_path": "/repo/CLAUDE.md"},
                    "tool_response": dict_resp,
                },
            ),
        ):
            adapter = get_adapter(harness_id)
            with self.subTest(harness=harness_id, kind="str"):
                ev_s = adapter.parse_input(str_payload, native_ev, {})
                self.assertLessEqual(len(ev_s.tool_response), 4096)
                self.assertIn("Showing lines 1-200 of 1000", ev_s.tool_response)
                self.assertIn("[... 800 more lines]", ev_s.tool_response)
            with self.subTest(harness=harness_id, kind="dict"):
                ev_d = adapter.parse_input(dict_payload, native_ev, {})
                self.assertLessEqual(len(ev_d.tool_response), 4096)
                self.assertIn("Output truncated", ev_d.tool_response)
                self.assertIn('"truncated":true', ev_d.tool_response)


if __name__ == "__main__":
    unittest.main()
