#!/usr/bin/env python3
"""test-ait-hooks-adapters.py -- unit tests for ait_hooks harness adapters.

Purpose: Verify Task 5 (ClaudeCodeAdapter) and subsequent adapter tasks of
plans/harness-agnostic-hooks/implementation-plan.md (v1.2): native ingress
parsing (including PR #205 Grok compat keys and B-3/B-5 invariants), native
egress formatting across all lifecycle events, strict negative-key JSON egress
isolation (Review Focus #3 / Superpowers hardening), tool_display_name(), and
generate_config() (including Windows forward-slash normalization, Claude Code
PostToolUse Write|Edit gating per Review Focus #6, and Workflow|Execute matcher
preservation).

Isolation: All tests run in-memory or inside temporary directories with
isolated paths. Nothing touches the real HOME or ~/.aitools.

Usage: python3 tests/hooks/test-ait-hooks-adapters.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

from ait_hooks.adapters import get_adapter, list_adapters
from ait_hooks.ir import CAPABILITIES, CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext

CLAUDE_FORBIDDEN_KEYS: frozenset[str] = frozenset(
    {
        "injectSteps",
        "permission",
        "additional_context",
        "followup_message",
        "user_message",
        "agent_message",
    }
)

ANTIGRAVITY_FORBIDDEN_KEYS: frozenset[str] = frozenset(
    {
        "hookSpecificOutput",
        "additionalContext",
        "permission",
        "additional_context",
        "followup_message",
        "user_message",
        "agent_message",
    }
)

ANTIGRAVITY_PRE_TOOL_ALLOWED_KEYS: frozenset[str] = frozenset(
    {
        "decision",
        "reason",
        "overwrite",
        "permissionOverrides",
    }
)

CURSOR_FORBIDDEN_KEYS: frozenset[str] = frozenset(
    {
        "hookSpecificOutput",
        "additionalContext",
        "injectSteps",
        "decision",
    }
)


def _assert_no_foreign_keys(
    test_case: unittest.TestCase,
    obj: Any,
    forbidden_keys: set[str] | frozenset[str],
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


def _make_ctx(root: Path, harness: str = "claude-code") -> RuntimeContext:
    home = root / "home"
    aitools_dir = home / ".aitools"
    return RuntimeContext(
        harness=harness,
        home=home,
        hooks_root=aitools_dir / "hooks",
        bin_root=aitools_dir / "bin",
        logs_root=aitools_dir / "logs",
        project_root=root / "repo",
        session_dir=root / "repo" / ".scratch" / "session-test-1",
    )


class TestClaudeCodeAdapter(unittest.TestCase):
    def setUp(self) -> None:
        self.adapter = get_adapter("claude-code")
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.ctx = _make_ctx(Path(self._tmp.name), harness="claude-code")

    def test_adapter_registered_and_tool_display_names(self) -> None:
        self.assertEqual(self.adapter.harness_id, "claude-code")
        self.assertIn("claude-code", list_adapters())

        expected_display = {
            "shell": "Bash",
            "file_read": "Read",
            "file_write": "Write/Edit",
            "file_search": "Grep/Glob",
            "subagent": "Agent",
            "workflow": "Workflow",
            "mcp": "MCP",
            "other": "Tool",
        }
        self.assertEqual(set(expected_display.keys()), set(CAPABILITIES))
        for cap in CAPABILITIES:
            name = self.adapter.tool_display_name(cap)  # type: ignore[arg-type]
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"Empty display name for capability {cap!r}")
            self.assertEqual(name, expected_display[cap])

    def test_assert_no_foreign_keys_detects_nested_violations(self) -> None:
        _assert_no_foreign_keys(
            self,
            {"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": "ok"}},
            CLAUDE_FORBIDDEN_KEYS,
        )
        with self.assertRaises(AssertionError):
            _assert_no_foreign_keys(
                self,
                {"hookSpecificOutput": {"additional_context": "leaked"}},
                CLAUDE_FORBIDDEN_KEYS,
            )
        with self.assertRaises(AssertionError):
            _assert_no_foreign_keys(
                self,
                {"nested": [{"injectSteps": []}]},
                CLAUDE_FORBIDDEN_KEYS,
            )

    def test_ingress_tool_capabilities_and_grok_compat_keys(self) -> None:
        # Bash, PowerShell & run_terminal_command -> shell
        for tool in ("Bash", "PowerShell", "run_terminal_command"):
            ev = self.adapter.parse_input(
                {
                    "session_id": "s1",
                    "cwd": "/repo",
                    "tool_name": tool,
                    "tool_input": {"command": "git status"},
                },
                "PreToolUse",
                {},
            )
            self.assertEqual(ev.harness, "claude-code")
            self.assertEqual(ev.event, "pre_tool_use")
            self.assertEqual(ev.capability, "shell")
            self.assertEqual(ev.native_tool, tool)
            self.assertEqual(ev.command, "git status")

        # Read & read_file (file_path else target_file else path) -> file_read
        ev_read = self.adapter.parse_input(
            {"tool_name": "Read", "tool_input": {"file_path": "/repo/a.py"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_read.capability, "file_read")
        self.assertEqual(ev_read.file_path, "/repo/a.py")

        ev_rf_target = self.adapter.parse_input(
            {"tool_name": "read_file", "tool_input": {"target_file": "/repo/b.py"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_rf_target.capability, "file_read")
        self.assertEqual(ev_rf_target.file_path, "/repo/b.py")

        ev_rf_path = self.adapter.parse_input(
            {"tool_name": "read_file", "tool_input": {"path": "/repo/c.py"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_rf_path.capability, "file_read")
        self.assertEqual(ev_rf_path.file_path, "/repo/c.py")

        # Write, Edit, write, search_replace (file_path else path) -> file_write
        for tool, key, expected in (
            ("Write", "file_path", "/repo/w.sh"),
            ("Edit", "file_path", "/repo/e.sh"),
            ("write", "path", "/repo/gw.sh"),
            ("search_replace", "path", "/repo/gsr.sh"),
        ):
            ev_fw = self.adapter.parse_input(
                {"tool_name": tool, "tool_input": {key: expected}},
                "PostToolUse",
                {},
            )
            self.assertEqual(ev_fw.event, "post_tool_use")
            self.assertEqual(ev_fw.capability, "file_write")
            self.assertEqual(ev_fw.native_tool, tool)
            self.assertEqual(ev_fw.file_path, expected)

        # Grep, Glob, grep (path) -> file_search
        for tool in ("Grep", "Glob", "grep"):
            ev_fs = self.adapter.parse_input(
                {"tool_name": tool, "tool_input": {"path": "/repo/registries"}},
                "PreToolUse",
                {},
            )
            self.assertEqual(ev_fs.capability, "file_search")
            self.assertEqual(ev_fs.file_path, "/repo/registries")

        # Agent, Task, spawn_subagent -> subagent
        ev_agent = self.adapter.parse_input(
            {
                "tool_name": "Agent",
                "tool_input": {"prompt": "audit hooks", "subagent_type": "Explore"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_agent.capability, "subagent")
        self.assertEqual(ev_agent.prompt, "audit hooks")
        self.assertEqual(ev_agent.subagent_type, "Explore")

        ev_task = self.adapter.parse_input(
            {
                "tool_name": "Task",
                "tool_input": {"prompt": "check docs", "subagent_type": "claude-code-guide"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_task.capability, "subagent")
        self.assertEqual(ev_task.prompt, "check docs")
        self.assertEqual(ev_task.subagent_type, "claude-code-guide")

        ev_spawn = self.adapter.parse_input(
            {
                "tool_name": "spawn_subagent",
                "tool_input": {"prompt": "grok child", "subagentType": "general-purpose"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_spawn.capability, "subagent")
        self.assertEqual(ev_spawn.prompt, "grok child")
        self.assertEqual(ev_spawn.subagent_type, "general-purpose")

        # Workflow & Execute -> workflow
        ev_wf = self.adapter.parse_input(
            {
                "tool_name": "Workflow",
                "tool_input": {"script": "agent('hi')", "scriptPath": "/tmp/wf.js"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_wf.capability, "workflow")
        self.assertEqual(ev_wf.workflow_script, "agent('hi')")
        self.assertEqual(ev_wf.workflow_script_path, "/tmp/wf.js")

        ev_exec = self.adapter.parse_input(
            {
                "tool_name": "Execute",
                "tool_input": {"code": "host.agent({prompt: 'hi'})"},
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_exec.capability, "workflow")
        self.assertEqual(ev_exec.workflow_script, "host.agent({prompt: 'hi'})")

        # mcp__server__tool -> mcp
        ev_mcp = self.adapter.parse_input(
            {"tool_name": "mcp__chrome_devtools__take_snapshot", "tool_input": {}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_mcp.capability, "mcp")
        self.assertEqual(ev_mcp.native_tool, "mcp__chrome_devtools__take_snapshot")

        # Unknown tool -> other
        ev_other = self.adapter.parse_input(
            {"tool_name": "WebSearch", "tool_input": {"query": "test"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_other.capability, "other")

    def test_ingress_lifecycle_events_and_pr205_b3_b5_invariants(self) -> None:
        # SessionStart (compact)
        ev_ss = self.adapter.parse_input(
            {
                "session_id": "sid-primary",
                "cwd": "/repo",
                "transcript_path": "/logs/t.jsonl",
                "source": "compact",
            },
            "SessionStart",
            {"GROK_SESSION_ID": "sid-env"},
        )
        self.assertEqual(ev_ss.event, "session_start")
        self.assertEqual(ev_ss.session_id, "sid-primary")
        self.assertEqual(ev_ss.session_source, "compact")
        self.assertEqual(ev_ss.transcript_path, "/logs/t.jsonl")

        # PR #205 B-3: session_id else sessionId else env GROK_SESSION_ID
        ev_sid_camel = self.adapter.parse_input(
            {"sessionId": "sid-camel", "transcriptPath": "/logs/g.jsonl"},
            "SessionStart",
            {"GROK_SESSION_ID": "sid-env"},
        )
        self.assertEqual(ev_sid_camel.session_id, "sid-camel")
        self.assertEqual(ev_sid_camel.transcript_path, "/logs/g.jsonl")

        ev_sid_env = self.adapter.parse_input(
            {"session_id": ""},
            "SessionStart",
            {"GROK_SESSION_ID": "sid-env"},
        )
        self.assertEqual(ev_sid_env.session_id, "sid-env")

        ev_sid_none = self.adapter.parse_input({}, "SessionStart", {})
        self.assertEqual(ev_sid_none.session_id, "")

        # PR #205 B-3: nested session_id inside tool_input MUST NOT hijack top-level session_id
        ev_nested_sid = self.adapter.parse_input(
            {"tool_name": "Bash", "tool_input": {"command": "ls", "session_id": "hijack"}},
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_nested_sid.session_id, "")

        # PR #205 B-5: top-level subagentType / subagent_type (null or "" -> "")
        ev_se_child = self.adapter.parse_input(
            {"session_id": "s1", "subagentType": "Explore"},
            "SessionEnd",
            {},
        )
        self.assertEqual(ev_se_child.event, "session_end")
        self.assertEqual(ev_se_child.subagent_context_type, "Explore")

        ev_se_snake = self.adapter.parse_input(
            {"session_id": "s1", "subagent_type": "general-purpose"},
            "SessionEnd",
            {},
        )
        self.assertEqual(ev_se_snake.subagent_context_type, "general-purpose")

        ev_se_null = self.adapter.parse_input(
            {"session_id": "s1", "subagentType": None},
            "SessionEnd",
            {},
        )
        self.assertEqual(ev_se_null.subagent_context_type, "")

        ev_se_empty = self.adapter.parse_input(
            {"session_id": "s1", "subagentType": ""},
            "SessionEnd",
            {},
        )
        self.assertEqual(ev_se_empty.subagent_context_type, "")

        # SubagentStart
        ev_sub = self.adapter.parse_input(
            {"session_id": "s1", "subagent_type": "Explore"},
            "SubagentStart",
            {},
        )
        self.assertEqual(ev_sub.event, "subagent_start")
        self.assertEqual(ev_sub.subagent_context_type, "Explore")

        # PreCompact (trigger else source -> compact_trigger; does not pollute session_source)
        ev_pc_trigger = self.adapter.parse_input(
            {"session_id": "s1", "trigger": "manual"},
            "PreCompact",
            {},
        )
        self.assertEqual(ev_pc_trigger.event, "pre_compact")
        self.assertEqual(ev_pc_trigger.compact_trigger, "manual")
        self.assertEqual(ev_pc_trigger.session_source, "")

        ev_pc_source = self.adapter.parse_input(
            {"session_id": "s1", "source": "auto"},
            "PreCompact",
            {},
        )
        self.assertEqual(ev_pc_source.event, "pre_compact")
        self.assertEqual(ev_pc_source.compact_trigger, "auto")
        self.assertEqual(ev_pc_source.session_source, "")

        # PostCompact (source -> compact_trigger)
        ev_postc = self.adapter.parse_input(
            {"session_id": "s1", "source": "manual"},
            "PostCompact",
            {},
        )
        self.assertEqual(ev_postc.event, "post_compact")
        self.assertEqual(ev_postc.compact_trigger, "manual")

        # Stop (Claude snake_case + Grok camelCase + reason)
        ev_stop_cc = self.adapter.parse_input(
            {
                "session_id": "s1",
                "stop_hook_active": True,
                "last_assistant_message": "Final handoff summary.",
            },
            "Stop",
            {},
        )
        self.assertEqual(ev_stop_cc.event, "stop")
        self.assertTrue(ev_stop_cc.continuation_active)
        self.assertEqual(ev_stop_cc.last_assistant_message, "Final handoff summary.")
        self.assertEqual(ev_stop_cc.stop_reason, "")

        ev_stop_grok = self.adapter.parse_input(
            {
                "sessionId": "s2",
                "lastAssistantMessage": "Grok reply.",
                "reason": "shutdown",
            },
            "Stop",
            {},
        )
        self.assertEqual(ev_stop_grok.event, "stop")
        self.assertFalse(ev_stop_grok.continuation_active)
        self.assertEqual(ev_stop_grok.last_assistant_message, "Grok reply.")
        self.assertEqual(ev_stop_grok.stop_reason, "shutdown")

        # UserPromptSubmit -> prompt_submit
        ev_ups = self.adapter.parse_input(
            {"session_id": "s1", "prompt": "Implement Task 5"},
            "UserPromptSubmit",
            {},
        )
        self.assertEqual(ev_ups.event, "prompt_submit")
        self.assertEqual(ev_ups.prompt, "Implement Task 5")

    def test_egress_pre_tool_use_deny_ask_observe_and_negative_keys(self) -> None:
        ev = CanonicalEvent(
            harness="claude-code",
            event="pre_tool_use",
            capability="shell",
            native_tool="Bash",
            command="git status && git log",
        )

        # 1) Default PreToolUse deny (enforce) -> exit 2 + stderr
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="standing_order_guard",
                action="deny",
                mode="enforce",
                reason="USO violation: no &&",
            ),
            ev,
            self.ctx,
        )
        self.assertEqual(rc, 2)
        self.assertEqual(out, "")
        self.assertIn("USO violation: no &&", err)

        # 2) PreToolUse deny with claude_style="permission_decision" -> exit 0 + single-line JSON
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="blocked_subagent_guard",
                action="deny",
                mode="enforce",
                reason="claude-code-guide is denied",
                metadata={"claude_style": "permission_decision"},
            ),
            ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed = json.loads(out)
        self.assertEqual(
            parsed,
            {
                "hookSpecificOutput": {
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "deny",
                    "permissionDecisionReason": "claude-code-guide is denied",
                }
            },
        )
        _assert_no_foreign_keys(self, parsed, CLAUDE_FORBIDDEN_KEYS)

        # 3) PreToolUse ask -> exit 0 + permissionDecision: "ask"
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="confirm_guard",
                action="ask",
                mode="enforce",
                reason="Confirm destructive command?",
            ),
            ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed_ask = json.loads(out)
        self.assertEqual(parsed_ask["hookSpecificOutput"]["hookEventName"], "PreToolUse")
        self.assertEqual(parsed_ask["hookSpecificOutput"]["permissionDecision"], "ask")
        self.assertEqual(
            parsed_ask["hookSpecificOutput"]["permissionDecisionReason"],
            "Confirm destructive command?",
        )
        _assert_no_foreign_keys(self, parsed_ask, CLAUDE_FORBIDDEN_KEYS)

        # 4) PreToolUse observe context -> exit 0 + single-line additionalContext (capped 10k) + stderr mirror
        huge_ctx = "X" * 12_500
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="delegation_duty_guard",
                action="allow",
                mode="observe",
                context=huge_ctx,
            ),
            ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed_obs = json.loads(out)
        self.assertEqual(parsed_obs["hookSpecificOutput"]["hookEventName"], "PreToolUse")
        self.assertEqual(len(parsed_obs["hookSpecificOutput"]["additionalContext"]), 10_000)
        self.assertEqual(err.strip(), "X" * 10_000)
        _assert_no_foreign_keys(self, parsed_obs, CLAUDE_FORBIDDEN_KEYS)

        # 5) Direct observe-mode deny verdict still never blocks (downgrades to allow + context)
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="obs_guard",
                action="deny",
                mode="observe",
                reason="would block",
                context="observe note",
                metadata={"claude_style": "permission_decision"},
            ),
            ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_down = json.loads(out)
        self.assertEqual(parsed_down["hookSpecificOutput"]["additionalContext"], "observe note")
        self.assertNotIn("permissionDecision", parsed_down["hookSpecificOutput"])
        _assert_no_foreign_keys(self, parsed_down, CLAUDE_FORBIDDEN_KEYS)

        # 6) Clean allow with no context -> exit 0, empty stdout & stderr
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="clean", action="allow", mode="enforce"),
            ev,
            self.ctx,
        )
        self.assertEqual((rc, out, err), (0, "", ""))

    def test_egress_post_tool_use_subagent_start_pre_compact_session_start_stop(self) -> None:
        # PostToolUse observe context -> additionalContext JSON + stderr mirror
        ev_post = CanonicalEvent(harness="claude-code", event="post_tool_use", capability="file_write")
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="sh_file_fixup", action="allow", mode="observe", context="Fixed CRLF"),
            ev_post,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed_post = json.loads(out)
        self.assertEqual(
            parsed_post,
            {
                "hookSpecificOutput": {
                    "hookEventName": "PostToolUse",
                    "additionalContext": "Fixed CRLF",
                }
            },
        )
        self.assertIn("Fixed CRLF", err)
        _assert_no_foreign_keys(self, parsed_post, CLAUDE_FORBIDDEN_KEYS)

        # SubagentStart observe context -> additionalContext JSON + stderr mirror
        ev_sub = CanonicalEvent(harness="claude-code", event="subagent_start")
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="subagent_skills_list", action="allow", mode="observe", context="Skills list"),
            ev_sub,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed_sub = json.loads(out)
        self.assertEqual(
            parsed_sub,
            {
                "hookSpecificOutput": {
                    "hookEventName": "SubagentStart",
                    "additionalContext": "Skills list",
                }
            },
        )
        self.assertIn("Skills list", err)
        _assert_no_foreign_keys(self, parsed_sub, CLAUDE_FORBIDDEN_KEYS)

        # PreCompact -> exit 0 + plain stdout (<= 1,500 chars)
        ev_pc = CanonicalEvent(harness="claude-code", event="pre_compact", compact_trigger="manual")
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="compaction_handoff",
                action="allow",
                mode="enforce",
                context="Keep exact handoff details.\n" + ("A" * 2_000),
                metadata={"claude_style": "plain_stdout"},
            ),
            ev_pc,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertLessEqual(len(out), 1_500)
        self.assertTrue(out.startswith("Keep exact handoff details."))
        with self.assertRaises(json.JSONDecodeError):
            json.loads(out)

        # PreCompact without explicit claude_style still emits plain stdout when context non-empty
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="compaction_handoff", action="allow", context="Preserve IDs"),
            ev_pc,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(out.strip(), "Preserve IDs")
        self.assertLessEqual(len(out), 1_500)

        # SessionStart normal startup -> plain stdout
        ev_ss_startup = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_source="startup",
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="session_start_init",
                action="allow",
                context="Session scratch directory: /repo/.scratch/session-1",
            ),
            ev_ss_startup,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertIn("Session scratch directory:", out)
        with self.assertRaises(json.JSONDecodeError):
            json.loads(out)

        # SessionStart compact -> hookSpecificOutput.additionalContext JSON
        ev_ss_compact = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_source="compact",
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="compaction_handoff",
                action="allow",
                context="Compacted at 2026-12-11T09:00:00Z; see /handoff.",
            ),
            ev_ss_compact,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed_ssc = json.loads(out)
        self.assertEqual(
            parsed_ssc,
            {
                "hookSpecificOutput": {
                    "hookEventName": "SessionStart",
                    "additionalContext": "Compacted at 2026-12-11T09:00:00Z; see /handoff.",
                }
            },
        )
        _assert_no_foreign_keys(self, parsed_ssc, CLAUDE_FORBIDDEN_KEYS)

        # Stop continue -> exit 2 + stderr reason
        ev_stop = CanonicalEvent(harness="claude-code", event="stop")
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="command_channel_stop",
                action="continue",
                mode="enforce",
                reason="Pending commander directive",
            ),
            ev_stop,
            self.ctx,
        )
        self.assertEqual(rc, 2)
        self.assertEqual(out, "")
        self.assertIn("Pending commander directive", err)

        # Stop allow -> exit 0, silent stdout/stderr
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="compaction_handoff", action="allow", mode="enforce"),
            ev_stop,
            self.ctx,
        )
        self.assertEqual((rc, out, err), (0, "", ""))

    def test_generate_config_paths_post_tool_use_gate_and_workflow_matcher(self) -> None:
        manifest: dict[str, Any] = {
            "schemaVersion": "2.0",
            "hooks": [
                {
                    "id": "session_start_init",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "session_start",
                    "harnesses": ["claude-code", "antigravity"],
                    "timeout_sec": 30,
                },
                {
                    "id": "compaction_handoff_start",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "event": "session_start",
                    "group": "compaction",
                    "matcher": "compact",
                    "harnesses": ["claude-code"],
                    "timeout_sec": 15,
                },
                {
                    "id": "compaction_handoff_multi",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "event": ["pre_compact", "post_compact", "post_tool_use", "stop"],
                    "group": "compaction",
                    "capabilities": [],
                    "harnesses": ["claude-code", "grok-tui"],
                    "timeout_sec": 15,
                },
                {
                    "id": "subagent_skills_list",
                    "module": "ait_hooks.hooks.subagent_skills_list",
                    "event": ["subagent_start", "post_tool_use"],
                    "group": "subagent_skills",
                    "harnesses": ["claude-code", "grok-tui"],
                    "timeout_sec": 15,
                },
                {
                    "id": "read_only_post_tool_should_be_gated",
                    "module": "ait_hooks.hooks.fake_post_read",
                    "event": "post_tool_use",
                    "group": "post_read",
                    "capabilities": ["file_read"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 10,
                },
                {
                    "id": "standing_order_guard",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "event": "pre_tool_use",
                    "group": "shell",
                    "capabilities": ["shell"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 10,
                },
                {
                    "id": "glossary_skill_guard",
                    "module": "ait_hooks.hooks.glossary_skill_guard",
                    "event": "pre_tool_use",
                    "group": "files",
                    "capabilities": ["file_read", "file_search"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 10,
                },
                {
                    "id": "delegation_duty_guard",
                    "module": "ait_hooks.hooks.delegation_duty_guard",
                    "event": "pre_tool_use",
                    "group": "subagent",
                    "capabilities": ["subagent"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 15,
                },
                {
                    "id": "blocked_subagent_guard",
                    "module": "ait_hooks.hooks.blocked_subagent_guard",
                    "event": "pre_tool_use",
                    "group": "subagent",
                    "capabilities": ["subagent"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 10,
                },
                {
                    "id": "workflow_delegation_guard",
                    "runner": "subprocess",
                    "script": "legacy/workflow-delegation-guard.sh",
                    "event": "pre_tool_use",
                    "group": "workflow",
                    "capabilities": ["workflow"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 20,
                },
                {
                    "id": "sh_file_fixup",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "event": "post_tool_use",
                    "group": "file_write",
                    "capabilities": ["file_write"],
                    "harnesses": ["claude-code"],
                    "timeout_sec": 15,
                },
                {
                    "id": "session_archive",
                    "module": "ait_hooks.hooks.session_archive",
                    "event": "session_end",
                    "group": "session_end",
                    "harnesses": ["claude-code"],
                    "timeout_sec": 30,
                },
                {
                    "id": "disabled_hook",
                    "module": "ait_hooks.hooks.disabled",
                    "event": "pre_tool_use",
                    "group": "disabled",
                    "capabilities": ["shell"],
                    "harnesses": ["claude-code"],
                    "enabled": False,
                },
                {
                    "id": "cursor_only_hook",
                    "module": "ait_hooks.hooks.cursor_only",
                    "event": "pre_tool_use",
                    "group": "cursor_only",
                    "capabilities": ["shell"],
                    "harnesses": ["cursor"],
                },
            ],
        }

        # Test Windows backslash input normalization -> forward slashes everywhere
        win_hooks_root = Path(r"C:\Users\jose\.aitools\hooks")
        win_python = r"C:\Python312\python.exe"
        cfg = self.adapter.generate_config(manifest, win_hooks_root, win_python, "windows")

        self.assertEqual(set(cfg.keys()), {"hooks"})
        hooks_map = cfg["hooks"]
        self.assertIsInstance(hooks_map, dict)

        # Verify schema and zero backslashes across all generated commands
        for event_name, groups in hooks_map.items():
            self.assertIsInstance(groups, list, f"{event_name} must be a list")
            self.assertTrue(groups, f"{event_name} must not be empty")
            for group_entry in groups:
                self.assertIn("matcher", group_entry)
                self.assertIsInstance(group_entry["matcher"], str)
                self.assertIn("hooks", group_entry)
                self.assertIsInstance(group_entry["hooks"], list)
                for handler in group_entry["hooks"]:
                    self.assertEqual(handler["type"], "command")
                    self.assertIsInstance(handler["command"], str)
                    self.assertNotIn("\\", handler["command"])
                    self.assertIn("C:/Python312/python.exe", handler["command"])
                    self.assertIn("C:/Users/jose/.aitools/hooks/dispatch.py", handler["command"])
                    self.assertIn("--harness claude-code", handler["command"])
                    self.assertIn(f"--event {event_name}", handler["command"])
                    self.assertIsInstance(handler["timeout"], int)
                    self.assertGreater(handler["timeout"], 0)

        # CRITICAL Review Focus #6: PostToolUse strictly gated to Write|Edit (NO matcher: ""!)
        self.assertIn("PostToolUse", hooks_map)
        post_matchers = [g["matcher"] for g in hooks_map["PostToolUse"]]
        self.assertEqual(post_matchers, ["Write|Edit"])
        self.assertNotIn("", post_matchers)

        # Workflow|Execute preserved for legacy/workflow-delegation-guard.sh
        pre_by_matcher = {g["matcher"]: g["hooks"] for g in hooks_map["PreToolUse"]}
        self.assertIn("Workflow|Execute", pre_by_matcher)
        self.assertIn("--group workflow", pre_by_matcher["Workflow|Execute"][0]["command"])

        # Subagent hooks multiplexed into ONE handler entry under PreToolUse
        subagent_entries = [
            g for g in hooks_map["PreToolUse"] if "--group subagent" in g["hooks"][0]["command"]
        ]
        self.assertEqual(len(subagent_entries), 1)
        self.assertEqual(subagent_entries[0]["hooks"][0]["timeout"], 15)

        # SessionStart has both "" and "compact"
        ss_matchers = [g["matcher"] for g in hooks_map["SessionStart"]]
        self.assertIn("", ss_matchers)
        self.assertIn("compact", ss_matchers)

        # SubagentStart, PreCompact, PostCompact, SessionEnd, Stop present
        for required_event in ("SubagentStart", "PreCompact", "PostCompact", "SessionEnd", "Stop"):
            self.assertIn(required_event, hooks_map)

        # Disabled and cursor-only hooks excluded
        all_commands = [
            h["command"]
            for groups in hooks_map.values()
            for g in groups
            for h in g["hooks"]
        ]
        self.assertFalse(any("--group disabled" in cmd for cmd in all_commands))
        self.assertFalse(any("--group cursor_only" in cmd for cmd in all_commands))

    def test_ingress_extracts_tool_response_and_read_range(self) -> None:
        ev_str = self.adapter.parse_input(
            {
                "tool_name": "Read",
                "tool_input": {
                    "file_path": "/repo/SKILL.md",
                    "offset": 10,
                    "limit": 200,
                    "start_line": 10,
                    "end_line": 209,
                    "byte_offset": 0,
                    "ignored_bool": True,
                },
                "tool_response": "Showing lines 10-209 of 500",
            },
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_str.capability, "file_read")
        self.assertEqual(ev_str.tool_response, "Showing lines 10-209 of 500")
        self.assertEqual(
            ev_str.read_range,
            {"start_line": 10, "end_line": 209, "byte_offset": 0, "offset": 10, "limit": 200},
        )

        # Dict tool_response serialized compactly and capped at <= 4096 chars (valid JSON); bool values ignored
        ev_dict = self.adapter.parse_input(
            {
                "tool_name": "Read",
                "tool_input": {"file_path": "/repo/SKILL.md", "offset": True, "limit": "bad"},
                "tool_output": {"text": "X" * 5000},
            },
            "PostToolUse",
            {},
        )
        self.assertLessEqual(len(ev_dict.tool_response), 4096)
        self.assertTrue(ev_dict.tool_response.startswith('{"text":"XXX'))
        self.assertEqual(json.loads(ev_dict.tool_response)["text"][:3], "XXX")
        self.assertEqual(ev_dict.read_range, {})

        # Empty dict/list tool_response normalizes to "" (never falsely triggers Tier 1)
        ev_empty = self.adapter.parse_input(
            {"tool_name": "Read", "tool_input": {"file_path": "/repo/a.md"}, "tool_response": {}},
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_empty.tool_response, "")

        # Non-file_read tool leaves read_range empty even if offset/limit present
        ev_non_read = self.adapter.parse_input(
            {"tool_name": "Bash", "tool_input": {"command": "ls", "offset": 5, "limit": 10}},
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_non_read.read_range, {})


class TestAntigravityAdapter(unittest.TestCase):
    def setUp(self) -> None:
        self.adapter = get_adapter("antigravity")
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.tmp_root = Path(self._tmp.name)
        self.ctx = _make_ctx(self.tmp_root, harness="antigravity")

    def test_adapter_registered_and_tool_display_names(self) -> None:
        self.assertEqual(self.adapter.harness_id, "antigravity")
        self.assertIn("antigravity", list_adapters())

        expected_display = {
            "shell": "run_command",
            "file_read": "read_file",
            "file_write": "write_file/edit_file",
            "file_search": "run_command (grep/find)",
            "subagent": "invoke_subagent",
            "workflow": "run_workflow",
            "mcp": "call_mcp_tool",
            "other": "tool",
        }
        self.assertEqual(set(expected_display.keys()), set(CAPABILITIES))
        for cap in CAPABILITIES:
            name = self.adapter.tool_display_name(cap)  # type: ignore[arg-type]
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"Empty display name for capability {cap!r}")
            self.assertEqual(name, expected_display[cap])

    def test_ingress_camel_case_tools_and_lifecycle_fields(self) -> None:
        # run_command -> shell (args.CommandLine), conversationId, workspacePaths[0], transcriptPath
        ev_cmd = self.adapter.parse_input(
            {
                "conversationId": "conv-123",
                "workspacePaths": ["/ws/primary", "/ws/secondary"],
                "transcriptPath": "/brain/conv-123/transcript.jsonl",
                "artifactDirectoryPath": "/brain/conv-123",
                "hookEventName": "PreToolUse",
                "toolCall": {
                    "id": "tc-1",
                    "name": "run_command",
                    "args": {"CommandLine": "git status"},
                },
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_cmd.harness, "antigravity")
        self.assertEqual(ev_cmd.event, "pre_tool_use")
        self.assertEqual(ev_cmd.session_id, "conv-123")
        self.assertEqual(ev_cmd.cwd, "/ws/primary")
        self.assertEqual(ev_cmd.transcript_path, "/brain/conv-123/transcript.jsonl")
        self.assertEqual(ev_cmd.tool_use_id, "tc-1")
        self.assertEqual(ev_cmd.capability, "shell")
        self.assertEqual(ev_cmd.native_tool, "run_command")
        self.assertEqual(ev_cmd.command, "git status")

        # Explicit cwd takes precedence over workspacePaths[0]
        ev_cwd = self.adapter.parse_input(
            {
                "conversationId": "conv-123",
                "cwd": "/explicit/cwd",
                "workspacePaths": ["/ws/primary"],
                "toolCall": {
                    "id": "tc-2",
                    "name": "read_file",
                    "args": {"Path": "/explicit/cwd/a.py"},
                },
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_cwd.cwd, "/explicit/cwd")
        self.assertEqual(ev_cwd.capability, "file_read")
        self.assertEqual(ev_cwd.file_path, "/explicit/cwd/a.py")

        # write_file / edit_file -> file_write (args.Path) + PostToolUse error field
        for tool_name in ("write_file", "edit_file"):
            ev_fw = self.adapter.parse_input(
                {
                    "conversationId": "conv-123",
                    "error": "permission denied",
                    "toolCall": {
                        "id": "tc-fw",
                        "name": tool_name,
                        "args": {"Path": "/repo/script.sh"},
                    },
                },
                "PostToolUse",
                {},
            )
            self.assertEqual(ev_fw.event, "post_tool_use")
            self.assertEqual(ev_fw.capability, "file_write")
            self.assertEqual(ev_fw.native_tool, tool_name)
            self.assertEqual(ev_fw.file_path, "/repo/script.sh")
            self.assertEqual(ev_fw.tool_error, "permission denied")

        # run_workflow -> workflow (args.Script / args.ScriptPath)
        ev_wf = self.adapter.parse_input(
            {
                "conversationId": "conv-123",
                "toolCall": {
                    "id": "tc-wf",
                    "name": "run_workflow",
                    "args": {
                        "Script": "parallel([agent('a')])",
                        "ScriptPath": "/repo/.scratch/wf.py",
                    },
                },
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_wf.capability, "workflow")
        self.assertEqual(ev_wf.workflow_script, "parallel([agent('a')])")
        self.assertEqual(ev_wf.workflow_script_path, "/repo/.scratch/wf.py")

        # call_mcp_tool and mcp_* -> mcp
        for mcp_tool in ("call_mcp_tool", "mcp_chrome_devtools_take_snapshot"):
            ev_mcp = self.adapter.parse_input(
                {
                    "conversationId": "conv-123",
                    "toolCall": {"id": "tc-mcp", "name": mcp_tool, "args": {}},
                },
                "PreToolUse",
                {},
            )
            self.assertEqual(ev_mcp.capability, "mcp")
            self.assertEqual(ev_mcp.native_tool, mcp_tool)

        # PreInvocation invocationNum & Stop fullyIdle / continuationActive / error
        ev_pre_inv = self.adapter.parse_input(
            {"conversationId": "conv-123", "invocationNum": 0, "lastUserInput": "Run tests"},
            "PreInvocation",
            {},
        )
        self.assertEqual(ev_pre_inv.event, "pre_model")
        self.assertEqual(ev_pre_inv.invocation_num, 0)
        self.assertEqual(ev_pre_inv.prompt, "Run tests")

        ev_stop = self.adapter.parse_input(
            {
                "conversationId": "conv-123",
                "fullyIdle": True,
                "continuationActive": True,
                "terminationReason": "NO_TOOL_CALL",
                "error": "minor warning",
            },
            "Stop",
            {},
        )
        self.assertEqual(ev_stop.event, "stop")
        self.assertTrue(ev_stop.fully_idle)
        self.assertTrue(ev_stop.continuation_active)
        self.assertEqual(ev_stop.stop_reason, "NO_TOOL_CALL")
        self.assertEqual(ev_stop.tool_error, "minor warning")

    def test_antigravity_strict_protojson_and_pending_context_drain(self) -> None:
        # 1) PreToolUse deny exits 0 (NEVER 2) with strict camelCase protojson & zero foreign keys
        ev_pre = CanonicalEvent(
            harness="antigravity",
            event="pre_tool_use",
            session_id="conv-1",
            capability="shell",
            native_tool="run_command",
            command="git status && git log",
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="standing_order_guard",
                action="deny",
                mode="enforce",
                reason="USO violation: avoid &&",
            ),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_deny = json.loads(out)
        self.assertEqual(parsed_deny, {"decision": "deny", "reason": "USO violation: avoid &&"})
        self.assertTrue(set(parsed_deny.keys()).issubset(ANTIGRAVITY_PRE_TOOL_ALLOWED_KEYS))
        _assert_no_foreign_keys(self, parsed_deny, ANTIGRAVITY_FORBIDDEN_KEYS)

        # PreToolUse ask also exits 0 with strict allowed keys
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="confirm_guard",
                action="ask",
                mode="enforce",
                reason="Confirm command?",
            ),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_ask = json.loads(out)
        self.assertEqual(parsed_ask, {"decision": "ask", "reason": "Confirm command?"})
        self.assertTrue(set(parsed_ask.keys()).issubset(ANTIGRAVITY_PRE_TOOL_ALLOWED_KEYS))
        _assert_no_foreign_keys(self, parsed_ask, ANTIGRAVITY_FORBIDDEN_KEYS)

        # 2a) PreToolUse observe-mode context -> exit 0 + {"decision":"allow"}, queues to ctx.session_dir
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="delegation_duty_guard",
                action="deny",
                mode="observe",
                reason="missing elements",
                context="Observe notice: include /delegate elements.",
            ),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_allow = json.loads(out)
        self.assertEqual(parsed_allow, {"decision": "allow"})
        self.assertTrue(set(parsed_allow.keys()).issubset(ANTIGRAVITY_PRE_TOOL_ALLOWED_KEYS))
        self.assertNotIn("injectSteps", parsed_allow)
        _assert_no_foreign_keys(self, parsed_allow, ANTIGRAVITY_FORBIDDEN_KEYS)
        assert self.ctx.session_dir is not None
        queue_file = self.ctx.session_dir / ".pending-context.jsonl"
        self.assertTrue(queue_file.is_file())

        # 3) Subsequent PreInvocation (invocationNum: 1) drains once into injectSteps; 2nd returns {}
        ev_inv1 = CanonicalEvent(
            harness="antigravity",
            event="pre_model",
            session_id="conv-1",
            invocation_num=1,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="pre_model_hook",
                action="allow",
                context="Turn-level notice that must be ignored on invocationNum > 0",
            ),
            ev_inv1,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_inv1 = json.loads(out)
        self.assertEqual(
            parsed_inv1,
            {
                "injectSteps": [
                    {
                        "systemMessage": {
                            "systemMessage": "Observe notice: include /delegate elements."
                        }
                    }
                ]
            },
        )
        _assert_no_foreign_keys(self, parsed_inv1, ANTIGRAVITY_FORBIDDEN_KEYS)
        self.assertFalse(queue_file.exists())

        ev_inv2 = CanonicalEvent(
            harness="antigravity",
            event="pre_model",
            session_id="conv-1",
            invocation_num=2,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="pre_model_hook",
                action="allow",
                context="Turn-level notice still ignored on invocationNum == 2",
            ),
            ev_inv2,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(json.loads(out), {})

        # 2b) Outside git repo (ctx.session_dir is None): artifactDirectoryPath/scratch fallback
        art_dir = self.tmp_root / "brain" / "conv-nogit"
        ctx_nogit = _make_ctx(self.tmp_root, harness="antigravity")
        ctx_nogit.project_root = None
        ctx_nogit.session_dir = None

        ev_pre_nogit = self.adapter.parse_input(
            {
                "conversationId": "conv-nogit",
                "artifactDirectoryPath": str(art_dir),
                "toolCall": {
                    "id": "tc-ng",
                    "name": "run_command",
                    "args": {"CommandLine": "ls"},
                },
            },
            "PreToolUse",
            {},
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="obs_nogit",
                action="allow",
                mode="observe",
                context="Artifact scratch queued context",
            ),
            ev_pre_nogit,
            ctx_nogit,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {"decision": "allow"})
        art_queue = art_dir / "scratch" / ".pending-context.jsonl"
        self.assertTrue(art_queue.is_file())

        ev_inv_nogit = self.adapter.parse_input(
            {
                "conversationId": "conv-nogit",
                "artifactDirectoryPath": str(art_dir),
                "invocationNum": 1,
            },
            "PreInvocation",
            {},
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="", action="allow"),
            ev_inv_nogit,
            ctx_nogit,
        )
        self.assertEqual(rc, 0)
        parsed_ng = json.loads(out)
        self.assertEqual(
            parsed_ng,
            {
                "injectSteps": [
                    {"systemMessage": {"systemMessage": "Artifact scratch queued context"}}
                ]
            },
        )
        _assert_no_foreign_keys(self, parsed_ng, ANTIGRAVITY_FORBIDDEN_KEYS)
        self.assertFalse(art_queue.exists())

        # 4) PreInvocation turn-level verdict.context injected ONLY when invocationNum == 0
        ev_inv0 = CanonicalEvent(
            harness="antigravity",
            event="pre_model",
            session_id="conv-1",
            invocation_num=0,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="turn_notice", action="allow", context="Turn 0 notice"),
            ev_inv0,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_inv0 = json.loads(out)
        self.assertEqual(
            parsed_inv0,
            {"injectSteps": [{"systemMessage": {"systemMessage": "Turn 0 notice"}}]},
        )
        _assert_no_foreign_keys(self, parsed_inv0, ANTIGRAVITY_FORBIDDEN_KEYS)

        # 5) PostToolUse emits {} (never overwriteResult) and queues non-empty verdict.context
        ev_post = CanonicalEvent(
            harness="antigravity",
            event="post_tool_use",
            session_id="conv-1",
            capability="file_write",
            native_tool="write_file",
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="sh_file_fixup",
                action="allow",
                context="Normalized CRLF on script.sh",
            ),
            ev_post,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_post = json.loads(out)
        self.assertEqual(parsed_post, {})
        self.assertNotIn("overwriteResult", parsed_post)
        _assert_no_foreign_keys(self, parsed_post, ANTIGRAVITY_FORBIDDEN_KEYS)

        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="", action="allow"),
            ev_inv1,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(
            json.loads(out),
            {
                "injectSteps": [
                    {"systemMessage": {"systemMessage": "Normalized CRLF on script.sh"}}
                ]
            },
        )

        # 6) SessionStart emits injectSteps when context non-empty, else {}
        ev_ss = CanonicalEvent(harness="antigravity", event="session_start", session_id="conv-1")
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="session_start_init", action="allow", context="Scratch ready."),
            ev_ss,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_ss = json.loads(out)
        self.assertEqual(
            parsed_ss,
            {"injectSteps": [{"systemMessage": {"systemMessage": "Scratch ready."}}]},
        )
        _assert_no_foreign_keys(self, parsed_ss, ANTIGRAVITY_FORBIDDEN_KEYS)

        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="session_start_init", action="allow", context=""),
            ev_ss,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {})

        # 7) invoke_subagent parses BOTH flat and Subagents[] array shapes
        ev_sub_flat = self.adapter.parse_input(
            {
                "conversationId": "conv-1",
                "toolCall": {
                    "id": "tc-sub-1",
                    "name": "invoke_subagent",
                    "args": {"Prompt": "Flat delegate prompt", "TypeName": "self"},
                },
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_sub_flat.capability, "subagent")
        self.assertEqual(ev_sub_flat.prompt, "Flat delegate prompt")
        self.assertEqual(ev_sub_flat.subagent_type, "self")

        ev_sub_array = self.adapter.parse_input(
            {
                "conversationId": "conv-1",
                "toolCall": {
                    "id": "tc-sub-2",
                    "name": "invoke_subagent",
                    "args": {
                        "Subagents": [
                            {"Prompt": "Array delegate prompt", "TypeName": "self", "Role": "Worker"}
                        ]
                    },
                },
            },
            "PreToolUse",
            {},
        )
        self.assertEqual(ev_sub_array.capability, "subagent")
        self.assertEqual(ev_sub_array.prompt, "Array delegate prompt")
        self.assertEqual(ev_sub_array.subagent_type, "self")

        # 8) Stop continue returns exit 0 + {"decision":"continue","reason":"..."} when continuationActive=False,
        # and {} when continuationActive=True
        ev_stop_go = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id="conv-1",
            continuation_active=False,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="command_channel_stop",
                action="continue",
                mode="enforce",
                reason="Pending directive from commander",
            ),
            ev_stop_go,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_stop = json.loads(out)
        self.assertEqual(
            parsed_stop,
            {"decision": "continue", "reason": "Pending directive from commander"},
        )
        _assert_no_foreign_keys(self, parsed_stop, ANTIGRAVITY_FORBIDDEN_KEYS)

        ev_stop_active = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id="conv-1",
            continuation_active=True,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="command_channel_stop",
                action="continue",
                mode="enforce",
                reason="Should not loop",
            ),
            ev_stop_active,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(json.loads(out), {})

    def test_antigravity_pre_invocation_deduplicates_parallel_pending_notices(self) -> None:
        """#271: parallel PreToolUse observe notices drain once per unique message on PreInvocation."""
        ev_pre = CanonicalEvent(
            harness="antigravity",
            event="pre_tool_use",
            session_id="conv-par",
            capability="subagent",
            native_tool="invoke_subagent",
        )
        for text in ("dup notice", "unique notice", "dup notice", "dup notice"):
            rc, out, err = self.adapter.format_output(
                HookVerdict(hook_id="delegation_duty_guard", action="allow", mode="observe", context=text),
                ev_pre,
                self.ctx,
            )
            self.assertEqual(rc, 0)
            self.assertEqual(err, "")
            self.assertEqual(json.loads(out), {"decision": "allow"})

        ev_inv = CanonicalEvent(
            harness="antigravity",
            event="pre_model",
            session_id="conv-par",
            invocation_num=1,
        )
        rc, out, err = self.adapter.format_output(HookVerdict(hook_id="", action="allow"), ev_inv, self.ctx)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed = json.loads(out)
        self.assertEqual(
            parsed,
            {"injectSteps": [{"systemMessage": {"systemMessage": "dup notice\n\nunique notice"}}]},
        )
        _assert_no_foreign_keys(self, parsed, ANTIGRAVITY_FORBIDDEN_KEYS)

    def test_generate_config_named_hooks_grouped_vs_flat_and_platforms(self) -> None:
        manifest: dict[str, Any] = {
            "schemaVersion": "2.0",
            "hooks": [
                {
                    "id": "session_start_init",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "session_start",
                    "harnesses": ["antigravity"],
                    "timeout_sec": 30,
                },
                {
                    "id": "pre_model_drain",
                    "module": "ait_hooks.hooks.pre_model_drain",
                    "event": "pre_model",
                    "group": "pre_invocation",
                    "harnesses": ["antigravity"],
                    "timeout_sec": 10,
                },
                {
                    "id": "standing_order_guard",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "event": "pre_tool_use",
                    "group": "shell",
                    "capabilities": ["shell"],
                    "harnesses": ["antigravity"],
                    "timeout_sec": 15,
                },
                {
                    "id": "glossary_skill_guard",
                    "module": "ait_hooks.hooks.glossary_skill_guard",
                    "event": "pre_tool_use",
                    "group": "files",
                    "capabilities": ["file_read", "file_search"],
                    "harnesses": ["antigravity"],
                    "timeout_sec": 10,
                },
                {
                    "id": "sh_file_fixup",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "event": "post_tool_use",
                    "group": "file_write",
                    "capabilities": ["file_write"],
                    "harnesses": ["antigravity"],
                    "timeout_sec": 15,
                },
                {
                    "id": "command_channel_stop",
                    "module": "ait_hooks.hooks.command_channel_stop",
                    "event": "stop",
                    "group": "stop",
                    "harnesses": ["antigravity"],
                    "timeout_sec": 20,
                },
                {
                    "id": "claude_only_session_end",
                    "module": "ait_hooks.hooks.session_archive",
                    "event": "session_end",
                    "group": "session_end",
                    "harnesses": ["antigravity"],
                    "timeout_sec": 30,
                },
                {
                    "id": "disabled_agy",
                    "module": "ait_hooks.hooks.disabled",
                    "event": "pre_tool_use",
                    "group": "disabled",
                    "capabilities": ["shell"],
                    "harnesses": ["antigravity"],
                    "enabled": False,
                },
            ],
        }

        # POSIX config
        posix_cfg = self.adapter.generate_config(
            manifest,
            Path("/Users/jose/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        expected_named = {
            "aitools-session_start",
            "aitools-pre_invocation",
            "aitools-shell",
            "aitools-files",
            "aitools-file_write",
            "aitools-stop",
        }
        self.assertEqual(set(posix_cfg.keys()), expected_named)

        for name, spec in posix_cfg.items():
            self.assertIs(spec["enabled"], True, f"{name} must have enabled=True")

        # Tool events (PreToolUse / PostToolUse) MUST be grouped [{"matcher": ..., "hooks": [...]}]
        shell_pre = posix_cfg["aitools-shell"]["PreToolUse"]
        self.assertEqual(len(shell_pre), 1)
        self.assertEqual(shell_pre[0]["matcher"], "run_command")
        self.assertIn("hooks", shell_pre[0])
        self.assertEqual(shell_pre[0]["hooks"][0]["type"], "command")
        self.assertIn("/usr/local/bin/python3", shell_pre[0]["hooks"][0]["command"])
        self.assertIn('"/Users/jose/.aitools/hooks/dispatch.py"', shell_pre[0]["hooks"][0]["command"])
        self.assertIn("--harness antigravity --event PreToolUse --group shell", shell_pre[0]["hooks"][0]["command"])
        self.assertEqual(shell_pre[0]["hooks"][0]["timeout"], 15)

        files_pre = posix_cfg["aitools-files"]["PreToolUse"]
        self.assertEqual(files_pre[0]["matcher"], "read_file")

        fw_post = posix_cfg["aitools-file_write"]["PostToolUse"]
        self.assertEqual(len(fw_post), 1)
        self.assertEqual(fw_post[0]["matcher"], "write_file|edit_file")
        self.assertIn("hooks", fw_post[0])

        # Non-tool events (SessionStart / PreInvocation / Stop) MUST be flat [{"type": "command", ...}]
        for key, ev_name in (
            ("aitools-session_start", "SessionStart"),
            ("aitools-pre_invocation", "PreInvocation"),
            ("aitools-stop", "Stop"),
        ):
            handlers = posix_cfg[key][ev_name]
            self.assertEqual(len(handlers), 1)
            self.assertEqual(handlers[0]["type"], "command")
            self.assertIn(f"--harness antigravity --event {ev_name}", handlers[0]["command"])
            self.assertNotIn("hooks", handlers[0])
            self.assertNotIn("matcher", handlers[0])

        # Windows cmd /c config uses backslashes: space-free python_exe unquoted (avoids cmd /c Rule 2),
        # space-containing python_exe prefixed with `call "..."`
        win_cfg = self.adapter.generate_config(
            manifest,
            Path(r"C:\Users\jose\.aitools\hooks"),
            r"C:\Python312\python.exe",
            "windows",
        )
        win_cmd = win_cfg["aitools-shell"]["PreToolUse"][0]["hooks"][0]["command"]
        self.assertTrue(win_cmd.startswith(r'C:\Python312\python.exe '))
        self.assertIn(r'"C:\Users\jose\.aitools\hooks\dispatch.py"', win_cmd)
        self.assertNotIn("/", win_cmd)

        win_spaces_cfg = self.adapter.generate_config(
            manifest,
            Path(r"C:\Users\jose smith\.aitools\hooks"),
            r"C:\Program Files\Python312\python.exe",
            "windows",
        )
        win_spaces_cmd = win_spaces_cfg["aitools-shell"]["PreToolUse"][0]["hooks"][0]["command"]
        self.assertTrue(win_spaces_cmd.startswith(r'call "C:\Program Files\Python312\python.exe" '))
        self.assertIn(r'"C:\Users\jose smith\.aitools\hooks\dispatch.py"', win_spaces_cmd)
        self.assertNotIn("/", win_spaces_cmd)

    def test_ingress_read_file_extracts_range_and_post_tool_use_file_read_config(self) -> None:
        ev_rf = self.adapter.parse_input(
            {
                "conversationId": "conv-prg",
                "cwd": "/repo",
                "toolCall": {
                    "id": "tc-rf",
                    "name": "read_file",
                    "args": {
                        "Path": "/repo/shared/skills/delegate/SKILL.md",
                        "StartLine": 1,
                        "EndLine": 800,
                        "ByteOffset": 46080,
                    },
                },
            },
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_rf.event, "post_tool_use")
        self.assertEqual(ev_rf.capability, "file_read")
        self.assertEqual(ev_rf.file_path, "/repo/shared/skills/delegate/SKILL.md")
        self.assertEqual(ev_rf.tool_response, "")
        self.assertEqual(
            ev_rf.read_range,
            {"start_line": 1, "end_line": 800, "byte_offset": 46080},
        )

        # Bool args must not be treated as int in read_range
        ev_bool = self.adapter.parse_input(
            {
                "conversationId": "conv-prg",
                "toolCall": {
                    "id": "tc-rf2",
                    "name": "read_file",
                    "args": {"Path": "/repo/CLAUDE.md", "StartLine": True, "ByteOffset": False},
                },
                "toolResponse": "Partial read: truncated at the 46080-byte limit.",
            },
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_bool.read_range, {})
        self.assertIn("Partial read", ev_bool.tool_response)

        # PostToolUse(read_file) observe notice queues into .pending-context.jsonl and drains on PreInvocation
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="partial-read-guard",
                action="allow",
                mode="observe",
                context="[partial-read-guard] SKILL.md truncated; continue with ByteOffset=46080.",
            ),
            ev_rf,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(json.loads(out), {})

        ev_inv = CanonicalEvent(
            harness="antigravity",
            event="pre_model",
            session_id="conv-prg",
            invocation_num=1,
        )
        rc_i, out_i, err_i = self.adapter.format_output(
            HookVerdict(hook_id="", action="allow"),
            ev_inv,
            self.ctx,
        )
        self.assertEqual(rc_i, 0)
        self.assertEqual(err_i, "")
        parsed_i = json.loads(out_i)
        self.assertIn(
            "ByteOffset=46080",
            parsed_i["injectSteps"][0]["systemMessage"]["systemMessage"],
        )
        _assert_no_foreign_keys(self, parsed_i, ANTIGRAVITY_FORBIDDEN_KEYS)

        # Real hooks-manifest.json registers aitools-file_read PostToolUse matcher="read_file"
        real_manifest = json.loads(
            (HOOKS_DIR / "hooks-manifest.json").read_text(encoding="utf-8")
        )
        real_cfg = self.adapter.generate_config(
            real_manifest,
            Path("/Users/jose/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertIn("aitools-file_read", real_cfg)
        fr_post = real_cfg["aitools-file_read"]["PostToolUse"]
        self.assertEqual(len(fr_post), 1)
        self.assertEqual(fr_post[0]["matcher"], "read_file")
        self.assertIn(
            "--harness antigravity --event PostToolUse --group file_read",
            fr_post[0]["hooks"][0]["command"],
        )


class TestCursorAdapter(unittest.TestCase):
    def setUp(self) -> None:
        self.adapter = get_adapter("cursor")
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.tmp_root = Path(self._tmp.name)
        self.ctx = _make_ctx(self.tmp_root, harness="cursor")

    def test_adapter_registered_and_tool_display_names(self) -> None:
        self.assertEqual(self.adapter.harness_id, "cursor")
        self.assertIn("cursor", list_adapters())

        expected_display = {
            "shell": "Shell",
            "file_read": "Read",
            "file_write": "Write",
            "file_search": "Grep",
            "subagent": "Task",
            "workflow": "Workflow",
            "mcp": "MCP",
            "other": "Tool",
        }
        self.assertEqual(set(expected_display.keys()), set(CAPABILITIES))
        for cap in CAPABILITIES:
            name = self.adapter.tool_display_name(cap)  # type: ignore[arg-type]
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"Empty display name for capability {cap!r}")
            self.assertEqual(name, expected_display[cap])

    def test_ingress_cursor_tools_specialized_events_and_lifecycle(self) -> None:
        # preToolUse(Shell) & beforeShellExecution both extract command
        ev_shell = self.adapter.parse_input(
            {
                "conversation_id": "cur-1",
                "workspace_roots": ["/repo/root"],
                "transcript_path": "/cursor/t.jsonl",
                "tool_use_id": "tu-1",
                "tool_name": "Shell",
                "tool_input": {"command": "git diff"},
            },
            "preToolUse",
            {},
        )
        self.assertEqual(ev_shell.harness, "cursor")
        self.assertEqual(ev_shell.event, "pre_tool_use")
        self.assertEqual(ev_shell.session_id, "cur-1")
        self.assertEqual(ev_shell.cwd, "/repo/root")
        self.assertEqual(ev_shell.transcript_path, "/cursor/t.jsonl")
        self.assertEqual(ev_shell.tool_use_id, "tu-1")
        self.assertEqual(ev_shell.capability, "shell")
        self.assertEqual(ev_shell.native_tool, "Shell")
        self.assertEqual(ev_shell.command, "git diff")

        ev_bse = self.adapter.parse_input(
            {
                "conversation_id": "cur-1",
                "cwd": "/explicit/repo",
                "command": "npm test",
            },
            "beforeShellExecution",
            {},
        )
        self.assertEqual(ev_bse.event, "pre_tool_use")
        self.assertEqual(ev_bse.cwd, "/explicit/repo")
        self.assertEqual(ev_bse.capability, "shell")
        self.assertEqual(ev_bse.command, "npm test")

        # preToolUse(Read) & beforeReadFile extract file_path
        ev_read = self.adapter.parse_input(
            {"tool_name": "Read", "tool_input": {"file_path": "/repo/x.py"}},
            "preToolUse",
            {},
        )
        self.assertEqual(ev_read.capability, "file_read")
        self.assertEqual(ev_read.file_path, "/repo/x.py")

        ev_brf = self.adapter.parse_input(
            {"file_path": "/repo/y.py"},
            "beforeReadFile",
            {},
        )
        self.assertEqual(ev_brf.event, "pre_tool_use")
        self.assertEqual(ev_brf.capability, "file_read")
        self.assertEqual(ev_brf.file_path, "/repo/y.py")

        # preToolUse(Write) & afterFileEdit extract file_path
        ev_write = self.adapter.parse_input(
            {"tool_name": "Write", "tool_input": {"file_path": "/repo/w.sh"}},
            "preToolUse",
            {},
        )
        self.assertEqual(ev_write.capability, "file_write")
        self.assertEqual(ev_write.file_path, "/repo/w.sh")

        ev_afe = self.adapter.parse_input(
            {"file_path": "/repo/edited.sh"},
            "afterFileEdit",
            {},
        )
        self.assertEqual(ev_afe.event, "post_tool_use")
        self.assertEqual(ev_afe.capability, "file_write")
        self.assertEqual(ev_afe.file_path, "/repo/edited.sh")

        # preToolUse(Grep) -> file_search
        ev_grep = self.adapter.parse_input(
            {"tool_name": "Grep", "tool_input": {"path": "/repo/src"}},
            "preToolUse",
            {},
        )
        self.assertEqual(ev_grep.capability, "file_search")
        self.assertEqual(ev_grep.file_path, "/repo/src")

        # preToolUse(Task) & subagentStart extract task -> prompt and subagent_type
        ev_task = self.adapter.parse_input(
            {
                "tool_name": "Task",
                "tool_input": {"task": "Audit adapters", "subagent_type": "Explore"},
            },
            "preToolUse",
            {},
        )
        self.assertEqual(ev_task.capability, "subagent")
        self.assertEqual(ev_task.prompt, "Audit adapters")
        self.assertEqual(ev_task.subagent_type, "Explore")

        ev_sub = self.adapter.parse_input(
            {
                "conversation_id": "cur-1",
                "task": "Implement Cursor adapter",
                "subagent_type": "general-purpose",
            },
            "subagentStart",
            {},
        )
        self.assertEqual(ev_sub.event, "subagent_start")
        self.assertEqual(ev_sub.capability, "subagent")
        self.assertEqual(ev_sub.prompt, "Implement Cursor adapter")
        self.assertEqual(ev_sub.subagent_type, "general-purpose")
        self.assertEqual(ev_sub.subagent_context_type, "general-purpose")

        # preToolUse(MCP:tool) & beforeMCPExecution -> mcp
        ev_mcp = self.adapter.parse_input(
            {"tool_name": "MCP:chrome_snapshot", "tool_input": {}},
            "preToolUse",
            {},
        )
        self.assertEqual(ev_mcp.capability, "mcp")
        self.assertEqual(ev_mcp.native_tool, "MCP:chrome_snapshot")

        ev_bmcp = self.adapter.parse_input(
            {"tool_name": "chrome_snapshot"},
            "beforeMCPExecution",
            {},
        )
        self.assertEqual(ev_bmcp.event, "pre_tool_use")
        self.assertEqual(ev_bmcp.capability, "mcp")

        # sessionStart, sessionEnd, stop
        ev_ss = self.adapter.parse_input({"conversation_id": "cur-1"}, "sessionStart", {})
        self.assertEqual(ev_ss.event, "session_start")
        self.assertEqual(ev_ss.session_id, "cur-1")

        ev_se = self.adapter.parse_input({"conversation_id": "cur-1"}, "sessionEnd", {})
        self.assertEqual(ev_se.event, "session_end")

        ev_stop = self.adapter.parse_input(
            {"conversation_id": "cur-1", "continuation_active": True, "status": "completed"},
            "stop",
            {},
        )
        self.assertEqual(ev_stop.event, "stop")
        self.assertTrue(ev_stop.continuation_active)
        self.assertEqual(ev_stop.stop_reason, "completed")

    def test_egress_cursor_permission_hooks_pending_drain_and_negative_keys(self) -> None:
        # 1) preToolUse / beforeShellExecution / beforeReadFile deny -> exit 0 + permission:deny
        for native_ev, payload in (
            ("preToolUse", {"tool_name": "Shell", "tool_input": {"command": "a && b"}}),
            ("beforeShellExecution", {"command": "a && b"}),
            ("beforeReadFile", {"file_path": "/repo/registries/glossary.json"}),
        ):
            ev = self.adapter.parse_input(payload, native_ev, {})
            rc, out, err = self.adapter.format_output(
                HookVerdict(
                    hook_id="guard",
                    action="deny",
                    mode="enforce",
                    reason="Blocked by policy",
                ),
                ev,
                self.ctx,
            )
            self.assertEqual(rc, 0)
            self.assertEqual(err, "")
            parsed = json.loads(out)
            self.assertEqual(
                parsed,
                {
                    "permission": "deny",
                    "user_message": "Blocked by policy",
                    "agent_message": "Blocked by policy",
                },
            )
            _assert_no_foreign_keys(self, parsed, CURSOR_FORBIDDEN_KEYS)

        # 2) preToolUse ask -> exit 0 + permission:ask
        ev_pre = CanonicalEvent(
            harness="cursor",
            event="pre_tool_use",
            session_id="cur-1",
            capability="shell",
            native_tool="Shell",
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="confirm_guard",
                action="ask",
                mode="enforce",
                reason="Approve shell call?",
            ),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_ask = json.loads(out)
        self.assertEqual(
            parsed_ask,
            {
                "permission": "ask",
                "user_message": "Approve shell call?",
                "agent_message": "Approve shell call?",
            },
        )
        _assert_no_foreign_keys(self, parsed_ask, CURSOR_FORBIDDEN_KEYS)

        # 3) preToolUse observe context -> exit 0 + {"permission":"allow"} (ZERO additional_context!)
        #    and enqueues to .pending-context.jsonl; postToolUse drains & joins; 2nd postToolUse -> {}
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="delegation_duty_guard",
                action="deny",
                mode="observe",
                reason="missing elements",
                context="Queued observe warning",
            ),
            ev_pre,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_obs = json.loads(out)
        self.assertEqual(parsed_obs, {"permission": "allow"})
        self.assertNotIn("additional_context", parsed_obs)
        _assert_no_foreign_keys(self, parsed_obs, CURSOR_FORBIDDEN_KEYS)
        assert self.ctx.session_dir is not None
        self.assertTrue((self.ctx.session_dir / ".pending-context.jsonl").is_file())

        ev_post = CanonicalEvent(
            harness="cursor",
            event="post_tool_use",
            session_id="cur-1",
            capability="shell",
            native_tool="Shell",
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="post_note",
                action="allow",
                context="PostToolUse follow-up note",
            ),
            ev_post,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_post = json.loads(out)
        self.assertEqual(
            parsed_post,
            {"additional_context": "Queued observe warning\n\nPostToolUse follow-up note"},
        )
        _assert_no_foreign_keys(self, parsed_post, CURSOR_FORBIDDEN_KEYS)

        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="", action="allow"),
            ev_post,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {})

        # 4) sessionStart emits additional_context or {}
        ev_ss = CanonicalEvent(harness="cursor", event="session_start", session_id="cur-1")
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="session_start_init", action="allow", context="Cursor session ready"),
            ev_ss,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_ss = json.loads(out)
        self.assertEqual(parsed_ss, {"additional_context": "Cursor session ready"})
        _assert_no_foreign_keys(self, parsed_ss, CURSOR_FORBIDDEN_KEYS)

        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="session_start_init", action="allow", context=""),
            ev_ss,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {})

        # 5) stop continue emits followup_message when continuation_active=False, else {}
        ev_stop_go = CanonicalEvent(
            harness="cursor",
            event="stop",
            session_id="cur-1",
            continuation_active=False,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="command_channel_stop",
                action="continue",
                mode="enforce",
                reason="Run remaining checks",
            ),
            ev_stop_go,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        parsed_stop = json.loads(out)
        self.assertEqual(parsed_stop, {"followup_message": "Run remaining checks"})
        _assert_no_foreign_keys(self, parsed_stop, CURSOR_FORBIDDEN_KEYS)

        ev_stop_active = CanonicalEvent(
            harness="cursor",
            event="stop",
            session_id="cur-1",
            continuation_active=True,
        )
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="command_channel_stop",
                action="continue",
                mode="enforce",
                reason="Do not loop",
            ),
            ev_stop_active,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {})

    def test_cursor_post_tool_use_deduplicates_parallel_pending_notices(self) -> None:
        """#271: parallel preToolUse observe notices drain once per unique message on postToolUse."""
        ev_pre = CanonicalEvent(
            harness="cursor",
            event="pre_tool_use",
            session_id="cur-par",
            capability="subagent",
            native_tool="Task",
        )
        for text in ("cursor dup", "cursor unique", "cursor dup"):
            rc, out, err = self.adapter.format_output(
                HookVerdict(hook_id="delegation_duty_guard", action="allow", mode="observe", context=text),
                ev_pre,
                self.ctx,
            )
            self.assertEqual(rc, 0)
            self.assertEqual(err, "")
            self.assertEqual(json.loads(out), {"permission": "allow"})

        ev_post = CanonicalEvent(
            harness="cursor",
            event="post_tool_use",
            session_id="cur-par",
            capability="subagent",
            native_tool="Task",
        )
        rc, out, err = self.adapter.format_output(HookVerdict(hook_id="", action="allow"), ev_post, self.ctx)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed = json.loads(out)
        self.assertEqual(parsed, {"additional_context": "cursor dup\n\ncursor unique"})
        _assert_no_foreign_keys(self, parsed, CURSOR_FORBIDDEN_KEYS)

    def test_generate_config_version_1_flat_handlers(self) -> None:
        manifest: dict[str, Any] = {
            "schemaVersion": "2.0",
            "hooks": [
                {
                    "id": "session_start_init",
                    "module": "ait_hooks.hooks.session_start_init",
                    "event": "session_start",
                    "group": "session_start",
                    "harnesses": ["cursor"],
                    "timeout_sec": 30,
                },
                {
                    "id": "session_archive",
                    "module": "ait_hooks.hooks.session_archive",
                    "event": "session_end",
                    "group": "session_end",
                    "harnesses": ["cursor"],
                    "timeout_sec": 30,
                },
                {
                    "id": "subagent_skills_list",
                    "module": "ait_hooks.hooks.subagent_skills_list",
                    "event": "subagent_start",
                    "group": "subagent_skills",
                    "harnesses": ["cursor"],
                    "timeout_sec": 15,
                },
                {
                    "id": "standing_order_guard",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "event": "pre_tool_use",
                    "group": "shell",
                    "capabilities": ["shell"],
                    "harnesses": ["cursor"],
                    "timeout_sec": 10,
                    "fail_mode": "closed",
                },
                {
                    "id": "glossary_skill_guard",
                    "module": "ait_hooks.hooks.glossary_skill_guard",
                    "event": "pre_tool_use",
                    "group": "files",
                    "capabilities": ["file_read", "file_search"],
                    "harnesses": ["cursor"],
                    "timeout_sec": 10,
                },
                {
                    "id": "sh_file_fixup",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "event": "post_tool_use",
                    "group": "file_write",
                    "capabilities": ["file_write"],
                    "harnesses": ["cursor"],
                    "timeout_sec": 15,
                },
                {
                    "id": "command_channel_stop",
                    "module": "ait_hooks.hooks.command_channel_stop",
                    "event": "stop",
                    "group": "stop",
                    "harnesses": ["cursor"],
                    "timeout_sec": 20,
                },
                {
                    "id": "disabled_cursor",
                    "module": "ait_hooks.hooks.disabled",
                    "event": "pre_tool_use",
                    "group": "disabled",
                    "capabilities": ["shell"],
                    "harnesses": ["cursor"],
                    "enabled": False,
                },
            ],
        }

        cfg = self.adapter.generate_config(
            manifest,
            Path(r"C:\Users\jose\.aitools\hooks"),
            r"C:\Python312\python.exe",
            "windows",
        )
        self.assertEqual(cfg["version"], 1)
        self.assertEqual(set(cfg.keys()), {"version", "hooks"})

        hooks_map = cfg["hooks"]
        for req_event in (
            "preToolUse",
            "postToolUse",
            "sessionStart",
            "sessionEnd",
            "subagentStart",
            "stop",
        ):
            self.assertIn(req_event, hooks_map)
            handlers = hooks_map[req_event]
            self.assertIsInstance(handlers, list)
            self.assertTrue(handlers)
            for handler in handlers:
                self.assertNotIn("hooks", handler)
                self.assertIn("command", handler)
                self.assertNotIn("\\", handler["command"])
                self.assertTrue(handler["command"].startswith('& "C:/Python312/python.exe" '))
                self.assertIn("C:/Users/jose/.aitools/hooks/dispatch.py", handler["command"])
                self.assertIn(f"--harness cursor --event {req_event}", handler["command"])
                self.assertIsInstance(handler["timeout"], int)
                self.assertGreater(handler["timeout"], 0)

        # Windows PowerShell with space-containing python_exe MUST start with `& "..."`
        win_spaces_cfg = self.adapter.generate_config(
            manifest,
            Path(r"C:\Users\jose smith\.aitools\hooks"),
            r"C:\Program Files\Python312\python.exe",
            "windows",
        )
        win_spaces_cmd = win_spaces_cfg["hooks"]["preToolUse"][0]["command"]
        self.assertTrue(win_spaces_cmd.startswith('& "C:/Program Files/Python312/python.exe" '))
        self.assertIn('"C:/Users/jose smith/.aitools/hooks/dispatch.py"', win_spaces_cmd)
        self.assertNotIn("\\", win_spaces_cmd)

        # POSIX omits PowerShell `& ` call operator
        posix_cfg = self.adapter.generate_config(
            manifest,
            Path("/Users/jose/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        posix_cmd = posix_cfg["hooks"]["preToolUse"][0]["command"]
        self.assertTrue(posix_cmd.startswith("/usr/local/bin/python3 "))
        self.assertFalse(posix_cmd.startswith("& "))

        pre_by_matcher = {h["matcher"]: h for h in hooks_map["preToolUse"]}
        self.assertIn("Shell", pre_by_matcher)
        self.assertIs(pre_by_matcher["Shell"]["failClosed"], True)
        self.assertIn("Read|Grep", pre_by_matcher)
        self.assertNotIn("failClosed", pre_by_matcher["Read|Grep"])

        self.assertEqual(hooks_map["postToolUse"][0]["matcher"], "Write")
        self.assertNotIn("matcher", hooks_map["sessionStart"][0])
        self.assertNotIn("matcher", hooks_map["stop"][0])

        all_cmds = [h["command"] for hs in hooks_map.values() for h in hs]
        self.assertFalse(any("--group disabled" in c for c in all_cmds))

    def test_ingress_read_tool_response_and_post_tool_use_file_read_config(self) -> None:
        ev_read = self.adapter.parse_input(
            {
                "conversation_id": "cur-prg",
                "cwd": "/repo",
                "tool_name": "Read",
                "tool_input": {
                    "file_path": "/repo/SKILL.md",
                    "offset": 1,
                    "limit": 800,
                },
                "tool_output": "Showing lines 1-800 of 1200\ncontent",
            },
            "postToolUse",
            {},
        )
        self.assertEqual(ev_read.event, "post_tool_use")
        self.assertEqual(ev_read.capability, "file_read")
        self.assertEqual(ev_read.tool_response, "Showing lines 1-800 of 1200\ncontent")
        self.assertEqual(ev_read.read_range, {"offset": 1, "limit": 800})

        # Real hooks-manifest.json registers postToolUse matcher="Read" with --group file_read
        real_manifest = json.loads(
            (HOOKS_DIR / "hooks-manifest.json").read_text(encoding="utf-8")
        )
        real_cfg = self.adapter.generate_config(
            real_manifest,
            Path("/Users/jose/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        post_handlers = real_cfg["hooks"]["postToolUse"]
        read_handlers = [h for h in post_handlers if h.get("matcher") == "Read"]
        self.assertEqual(len(read_handlers), 1)
        self.assertIn("--group file_read", read_handlers[0]["command"])

    def test_tool_response_preserves_head_and_tail_for_large_strings_and_dicts(self) -> None:
        """Important #1 & Minor #1: shared base extract_tool_response preserves head + tail <= 4,096 chars."""
        from ait_hooks.adapters import base as adapter_base

        self.assertTrue(callable(getattr(adapter_base, "extract_tool_response", None)))
        self.assertTrue(callable(getattr(adapter_base, "extract_read_range", None)))

        big_str = (
            "Showing lines 1-200 of 1000\n"
            + "".join(f"{idx}: " + ("x" * 60) + "\n" for idx in range(1, 200))
            + "\n[... 800 more lines]\n"
        )
        self.assertGreater(len(big_str), 10_000)

        for harness_id, native_ev, payload in (
            (
                "cursor",
                "postToolUse",
                {
                    "conversation_id": "ht-cur",
                    "cwd": "/repo",
                    "tool_name": "Read",
                    "tool_input": {"file_path": "/repo/CLAUDE.md"},
                    "tool_response": big_str,
                },
            ),
            (
                "antigravity",
                "PostToolUse",
                {
                    "conversationId": "ht-agy",
                    "cwd": "/repo",
                    "toolCall": {"name": "read_file", "args": {"Path": "/repo/CLAUDE.md"}},
                    "toolOutput": big_str,
                },
            ),
            (
                "claude-code",
                "PostToolUse",
                {
                    "session_id": "ht-cc",
                    "cwd": "/repo",
                    "tool_name": "Read",
                    "tool_input": {"file_path": "/repo/CLAUDE.md"},
                    "tool_response": big_str,
                },
            ),
        ):
            with self.subTest(harness=harness_id, kind="large_str"):
                ev = get_adapter(harness_id).parse_input(payload, native_ev, {})
                self.assertLessEqual(len(ev.tool_response), 4096)
                self.assertIn("Showing lines 1-200 of 1000", ev.tool_response)
                self.assertIn("[... 800 more lines]", ev.tool_response)

        # Dict response with huge content + trailing metadata keys MUST preserve trailing keys <= 4,096 chars
        for dict_resp, expected_sub in (
            ({"content": "A" * 5000, "note": "Output truncated"}, "Output truncated"),
            ({"content": "B" * 8000, "truncated": True}, '"truncated":true'),
            (
                {"output": "HEAD_MARKER\n" + ("C" * 6000) + "\n[... 500 more lines]", "status": "partial"},
                "[... 500 more lines]",
            ),
        ):
            with self.subTest(dict_key=expected_sub):
                ev_dict = self.adapter.parse_input(
                    {
                        "conversation_id": "ht-dict",
                        "cwd": "/repo",
                        "tool_name": "Read",
                        "tool_input": {"file_path": "/repo/CLAUDE.md"},
                        "tool_response": dict_resp,
                    },
                    "postToolUse",
                    {},
                )
                self.assertLessEqual(len(ev_dict.tool_response), 4096)
                self.assertIn(expected_sub, ev_dict.tool_response)
                parsed_back = json.loads(ev_dict.tool_response)
                self.assertIsInstance(parsed_back, dict)


class TestCodexAdapterFixes(unittest.TestCase):
    """TDD tests for Me7bd-004 CodexAdapter & hooks-manifest.json fixes."""

    def setUp(self) -> None:
        self.adapter = get_adapter("codex")
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.ctx = _make_ctx(Path(self._tmp.name), harness="codex")

    def test_codex_manifest_and_default_matchers_apply_patch_and_spawn_agent(self) -> None:
        real_manifest = json.loads(
            (HOOKS_DIR / "hooks-manifest.json").read_text(encoding="utf-8")
        )
        caps = real_manifest["capabilities"]
        self.assertEqual(caps["file_write"]["codex"], "apply_patch|Edit|Write")
        self.assertEqual(caps["subagent"]["codex"], "spawn_agent|Agent|Task")
        # file_read MUST stay empty so standing_order_guard skips dedicated file-op checks on Codex
        self.assertEqual(caps["file_read"]["codex"], "")

        by_id = {h["id"]: h for h in real_manifest["hooks"]}
        for hid in (
            "subagent-skills-list",
            "compaction-handoff-session-start",
            "compaction-handoff-compact",
            "compaction-handoff-stop",
        ):
            self.assertIn("codex", by_id[hid]["harnesses"], f"{hid} missing codex harness")

        # HAK-11 observe-first soak preserved on Codex PreToolUse guards
        self.assertEqual(by_id["standing-order-guard"]["mode"]["codex"], "observe")
        self.assertEqual(by_id["delegation-duty-guard"]["mode"]["codex"], "observe")

        # Real manifest config generation
        cfg = self.adapter.generate_config(
            real_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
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

        post_matchers = [g["matcher"] for g in hooks["PostToolUse"]]
        self.assertIn("apply_patch|Edit|Write", post_matchers)

        pre_matchers = [g["matcher"] for g in hooks["PreToolUse"]]
        self.assertIn("spawn_agent|Agent|Task", pre_matchers)
        self.assertIn("Bash", pre_matchers)

        ss_by_matcher = {g["matcher"]: g for g in hooks["SessionStart"]}
        self.assertIn("", ss_by_matcher)
        self.assertIn("compact", ss_by_matcher)
        self.assertIn("--group session_start", ss_by_matcher[""]["hooks"][0]["command"])
        self.assertIn("--group compaction", ss_by_matcher["compact"]["hooks"][0]["command"])

        for ev_name, expected_group in (
            ("SubagentStart", "subagent_start"),
            ("PreCompact", "compaction"),
            ("PostCompact", "compaction"),
        ):
            grp = hooks[ev_name][0]
            self.assertEqual(grp["matcher"], "")
            h = grp["hooks"][0]
            self.assertIn(f"--harness codex --event {ev_name} --group {expected_group}", h["command"])
            self.assertIn("commandWindows", h)
            self.assertIn(f"--harness codex --event {ev_name} --group {expected_group}", h["commandWindows"])

        # Fallback _DEFAULT_CAPABILITY_MATCHERS (manifest omits capabilities)
        minimal_manifest: dict[str, Any] = {
            "hooks": [
                {
                    "id": "sh-file-fixup",
                    "module": "ait_hooks.hooks.sh_file_fixup",
                    "event": "post_tool_use",
                    "group": "file_write",
                    "capabilities": ["file_write"],
                    "harnesses": ["codex"],
                },
                {
                    "id": "delegation-duty-guard",
                    "module": "ait_hooks.hooks.delegation_duty_guard",
                    "event": "pre_tool_use",
                    "group": "subagent",
                    "capabilities": ["subagent"],
                    "harnesses": ["codex"],
                },
            ]
        }
        min_cfg = self.adapter.generate_config(
            minimal_manifest,
            Path("/Users/test/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertEqual(min_cfg["hooks"]["PostToolUse"][0]["matcher"], "apply_patch|Edit|Write")
        self.assertEqual(min_cfg["hooks"]["PreToolUse"][0]["matcher"], "spawn_agent|Agent|Task")

    def test_extract_apply_patch_file_paths_multi_file_and_backwards_compat(self) -> None:
        from ait_hooks.adapters import codex as codex_mod

        extract_all = getattr(codex_mod, "extract_apply_patch_file_paths")
        extract_one = codex_mod.extract_apply_patch_file_path

        multi_patch = (
            "*** Begin Patch\n"
            "*** Update File: README.md\n"
            "@@\n+doc\n"
            "*** Update File: scripts/one.sh\n"
            "@@\n+echo 1\n"
            "*** Add File: scripts/two.sh\n"
            "+#!/usr/bin/env bash\n"
            "*** Update File: scripts/old.sh\n"
            "*** Move to: scripts/moved.sh\n"
            "@@\n+echo moved\n"
            "*** Delete File: scripts/deleted.sh\n"
            "*** Update File: scripts/one.sh\n"
            "@@\n+echo 1b\n"
            "*** End Patch\n"
        )
        expected_tuple = ("README.md", "scripts/one.sh", "scripts/two.sh", "scripts/moved.sh")
        self.assertEqual(extract_all(multi_patch), expected_tuple)
        self.assertEqual(extract_one(multi_patch), "scripts/one.sh")

        ev_multi = self.adapter.parse_input(
            {
                "session_id": "cx-multi",
                "cwd": "/repo",
                "tool_name": "apply_patch",
                "tool_input": {"command": multi_patch},
            },
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_multi.file_paths, expected_tuple)
        self.assertEqual(ev_multi.file_path, "scripts/one.sh")

        # Unified diff with multiple .sh targets
        uni_patch = (
            "diff --git a/a.sh b/a.sh\n--- a/a.sh\n+++ b/a.sh\n@@ -1 +1 @@\n+a\n"
            "diff --git a/b.sh b/b.sh\n--- a/b.sh\n+++ b/b.sh\n@@ -1 +1 @@\n+b\n"
        )
        self.assertEqual(extract_all(uni_patch), ("a.sh", "b.sh"))
        self.assertEqual(extract_one(uni_patch), "a.sh")

        # Delete-only and empty inputs
        self.assertEqual(extract_all("*** Begin Patch\n*** Delete File: gone.sh\n*** End Patch\n"), ())
        self.assertEqual(extract_all(""), ())

        # Single-file Edit populates both file_path and file_paths
        ev_edit = self.adapter.parse_input(
            {"tool_name": "Edit", "tool_input": {"file_path": "scripts/single.sh"}},
            "PostToolUse",
            {},
        )
        self.assertEqual(ev_edit.file_path, "scripts/single.sh")
        self.assertEqual(ev_edit.file_paths, ("scripts/single.sh",))

    def test_codex_subagent_start_pre_compact_post_compact_ingress_and_egress(self) -> None:
        # SubagentStart ingress
        ev_sub = self.adapter.parse_input(
            {"session_id": "cx-sub", "cwd": "/repo", "agent_type": "worker"},
            "SubagentStart",
            {},
        )
        self.assertEqual(ev_sub.event, "subagent_start")
        self.assertEqual(ev_sub.subagent_type, "worker")
        self.assertEqual(ev_sub.subagent_context_type, "worker")

        # PreCompact ingress (trigger and source fallback)
        ev_pre_t = self.adapter.parse_input(
            {"session_id": "cx-pc", "cwd": "/repo", "trigger": "manual"},
            "PreCompact",
            {},
        )
        self.assertEqual(ev_pre_t.event, "pre_compact")
        self.assertEqual(ev_pre_t.compact_trigger, "manual")

        ev_pre_s = self.adapter.parse_input(
            {"session_id": "cx-pc2", "source": "auto"},
            "PreCompact",
            {},
        )
        self.assertEqual(ev_pre_s.event, "pre_compact")
        self.assertEqual(ev_pre_s.compact_trigger, "auto")

        # PostCompact ingress (source and trigger fallback)
        ev_post_s = self.adapter.parse_input(
            {"session_id": "cx-post", "source": "auto"},
            "PostCompact",
            {},
        )
        self.assertEqual(ev_post_s.event, "post_compact")
        self.assertEqual(ev_post_s.compact_trigger, "auto")

        ev_post_t = self.adapter.parse_input(
            {"session_id": "cx-post2", "trigger": "manual"},
            "PostCompact",
            {},
        )
        self.assertEqual(ev_post_t.event, "post_compact")
        self.assertEqual(ev_post_t.compact_trigger, "manual")

        # Egress for SubagentStart, PreCompact, PostCompact
        for ev_type, native_name in (
            ("subagent_start", "SubagentStart"),
            ("pre_compact", "PreCompact"),
            ("post_compact", "PostCompact"),
        ):
            ev = CanonicalEvent(harness="codex", event=ev_type)  # type: ignore[arg-type]
            rc, out, err = self.adapter.format_output(
                HookVerdict(hook_id="h", action="allow", mode="enforce", context="Codex lifecycle ctx"),
                ev,
                self.ctx,
            )
            self.assertEqual(rc, 0)
            self.assertEqual(err, "")
            self.assertNotIn("\n", out.rstrip("\n"))
            parsed = json.loads(out)
            self.assertEqual(
                parsed,
                {
                    "hookSpecificOutput": {
                        "hookEventName": native_name,
                        "additionalContext": "Codex lifecycle ctx",
                    }
                },
            )
            _assert_no_foreign_keys(self, parsed, CLAUDE_FORBIDDEN_KEYS)

            # Empty context -> silent (0, "", "")
            rc0, out0, err0 = self.adapter.format_output(
                HookVerdict(hook_id="h", action="allow", mode="enforce", context=""),
                ev,
                self.ctx,
            )
            self.assertEqual((rc0, out0, err0), (0, "", ""))


if __name__ == "__main__":
    unittest.main()
