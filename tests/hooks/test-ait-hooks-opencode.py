#!/usr/bin/env python3
"""test-ait-hooks-opencode.py -- TDD unit, integration, and Node.js async round-trip tests for OpenCode V2 Option C hook bridge.

Purpose: Verify Option C OpenCode V2 TypeScript-plugin hook architecture
(Me7bd-004 §4.2):
  - HarnessAdapter base `registration_mode` / `generate_files()` contract and
    `OpenCodeAdapter` registration (`parse_input`/`parse_event`,
    `format_output`/`emit_response`, `tool_display_name`, `generate_config`,
    `generate_files`);
  - OpenCode V2 event & tool normalization (`tool.before`/`tool.execute.before`,
    `tool.after`/`tool.execute.after`, `permission.evaluate`, `shell.create.before`,
    `session.context`/`session.prompt`/`session.compaction`/`session.created`/
    `session.idle`/`session.archived`, `shell`+`bash`, `read` with `offset`/`limit`
    and `event.result`, `write`/`edit`/`patch`, `glob`/`grep`, `subagent`,
    `execute` Code Mode canary, MCP `<server>_<tool>`);
  - Strict `pre_emit.py` wire validation, byte cap (`16_384`), protected keys
    (`action`, `updated_input`), and fail-open fallback for `"opencode"`;
  - Generated `@opencode/plugin` `Plugin.define` TypeScript shim static safety
    (ZERO `spawnSync` anywhere in source or comments, async `child_process.spawn`,
    manifest-derived tool pre-filter, `package.json` auto-discovery contract);
  - `hooks-manifest.json` registration (`tier: 1`, `registrationMode: "plugin-ts"`,
    all 7 capabilities, all `PreToolUse` guards + `partial-read-guard` in `"observe"`);
  - `scripts/register-hooks.py` `plugin-ts` deployment (presence guard, never
    creates `~/.config/opencode/` or `~/.opencode/`, no-touch `opencode.json`,
    idempotent rerun, backups strictly outside `plugins/` in
    `~/.aitools/backups/opencode-plugin/`, `--dry-run`, post-write zero-`spawnSync`
    rejection);
  - Real `dispatch.py --harness opencode` subprocess E2E (`standing-order-guard`,
    `glossary-skill-guard`, `delegation-duty-guard`, `partial-read-guard` via
    `event.result`, `sh-file-fixup`, `session-start-init`, `harness-db-stop-checkpoint`);
  - Real Node.js async `child_process.spawn` round-trip executing the exact
    unmodified generated `index.ts` against `dispatch.py --harness opencode`
    (0-spawn unmatched tool fast path, observe-mode `pendingContext` queue/drain,
    `session.created` -> `session.hook("context")` turn-1 scratch init, enforce
    `throw new Error(reason)`, `permission.evaluate`, `updated_input`, fail-open,
    and session cleanup).

Isolation: All tests run inside temporary directories with isolated HOME/USERPROFILE.
Nothing touches the real HOME, real ~/.config/opencode, or repository .scratch/.

Usage: python3 tests/hooks/test-ait-hooks-opencode.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import importlib.util
import json
import os
import re
import shutil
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
from ait_hooks.adapters.base import HarnessAdapter
from ait_hooks.dedup import should_skip_compat_duplicate
from ait_hooks.ir import CAPABILITIES, CanonicalEvent, HookVerdict
from ait_hooks.lib.pre_emit import (
    HARNESS_BYTE_CAPS,
    TRUNCATION_MARKER,
    fail_open_fallback,
    validate_and_sanitize,
)
from ait_hooks.runtime import RuntimeContext

OPENCODE_FORBIDDEN_KEYS: frozenset[str] = frozenset(
    {
        "decision",
        "permission",
        "hookSpecificOutput",
        "injectSteps",
        "additionalContext",
        "additional_context",
        "overwrite",
        "updatedInput",
        "user_message",
        "agent_message",
        "followup_message",
    }
)


def _assert_no_foreign_keys(
    tc: unittest.TestCase,
    obj: Any,
    forbidden: frozenset[str],
    *,
    path: str = "$",
) -> None:
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in forbidden:
                tc.fail(f"Foreign harness key {k!r} at {path}.{k} in {obj!r}")
            _assert_no_foreign_keys(tc, v, forbidden, path=f"{path}.{k}")
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            _assert_no_foreign_keys(tc, item, forbidden, path=f"{path}[{idx}]")


def _make_ctx(root: Path, *, harness: str = "opencode", project_root: Path | None = None) -> RuntimeContext:
    home = root / "home"
    aitools_dir = home / ".aitools"
    proj = project_root if project_root is not None else (root / "repo")
    return RuntimeContext(
        harness=harness,
        home=home,
        hooks_root=aitools_dir / "hooks",
        bin_root=aitools_dir / "bin",
        logs_root=aitools_dir / "logs",
        project_root=proj,
        session_dir=proj / ".scratch" / "session-oc-test-1",
    )


def _stage_hooks_root(dest_hooks: Path) -> None:
    dest_hooks.mkdir(parents=True, exist_ok=True)
    shutil.copy2(HOOKS_DIR / "dispatch.py", dest_hooks / "dispatch.py")
    shutil.copy2(MANIFEST_PATH, dest_hooks / "hooks-manifest.json")
    shutil.copytree(HOOKS_DIR / "ait_hooks", dest_hooks / "ait_hooks")
    legacy_src = HOOKS_DIR / "legacy"
    if legacy_src.is_dir():
        shutil.copytree(legacy_src, dest_hooks / "legacy")


def _clean_env(test_home: Path, *, path_val: str = "", extra: dict[str, str] | None = None) -> dict[str, str]:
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


def _run_dispatch(
    hooks_root: Path,
    test_home: Path,
    native_event: str,
    payload: dict[str, Any],
    *,
    group: str | None = None,
    hook_id: str | None = None,
    extra_env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    cmd = [
        sys.executable,
        str(hooks_root / "dispatch.py"),
        "--harness",
        "opencode",
        "--event",
        native_event,
        "--hooks-root",
        str(hooks_root),
    ]
    if group is not None:
        cmd.extend(["--group", group])
    if hook_id is not None:
        cmd.extend(["--hook", hook_id])
    env = _clean_env(test_home, path_val=os.environ.get("PATH", ""), extra=extra_env)
    return subprocess.run(
        cmd,
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        encoding="utf-8",
        env=env,
        timeout=30,
        check=False,
    )


def _detect_node_ts_version() -> tuple[str | None, tuple[int, int] | None]:
    node_exe = shutil.which("node")
    if not node_exe:
        return None, None
    try:
        proc = subprocess.run(
            [node_exe, "--version"],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None, None
    if proc.returncode != 0:
        return None, None
    m = re.match(r"^v?(\d+)\.(\d+)", proc.stdout.strip())
    if not m:
        return node_exe, None
    return node_exe, (int(m.group(1)), int(m.group(2)))


class TestOpenCodeAdapterContract(unittest.TestCase):
    """Base HarnessAdapter plugin-ts contract and OpenCodeAdapter identity."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-oc-contract-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.ctx = _make_ctx(self.root)

    def test_base_adapter_defaults_and_opencode_registration(self) -> None:
        self.assertEqual(HarnessAdapter.registration_mode, "json-config")
        agy = get_adapter("antigravity")
        self.assertEqual(agy.registration_mode, "json-config")
        self.assertEqual(agy.generate_files({}, self.root, sys.executable, "macos"), {})

        self.assertIn("opencode", list_adapters())
        adapter = get_adapter("opencode")
        self.assertEqual(adapter.harness_id, "opencode")
        self.assertEqual(adapter.registration_mode, "plugin-ts")
        self.assertEqual(adapter.generate_config({}, self.root, sys.executable, "macos"), {})

    def test_tool_display_names_cover_all_capabilities(self) -> None:
        adapter = get_adapter("opencode")
        expected = {
            "shell": "shell",
            "file_read": "read",
            "file_write": "write/edit/patch",
            "file_search": "glob/grep",
            "subagent": "subagent",
            "workflow": "execute",
            "mcp": "MCP",
            "other": "tool",
        }
        self.assertEqual(set(expected.keys()), set(CAPABILITIES))
        for cap, want in expected.items():
            self.assertEqual(adapter.tool_display_name(cap), want)  # type: ignore[arg-type]

    def test_parse_event_and_emit_response_aliases(self) -> None:
        adapter = get_adapter("opencode")
        raw = {
            "session_id": "oc-alias-1",
            "cwd": str(self.root),
            "tool": "shell",
            "input": {"command": "git status"},
        }
        ev_a = adapter.parse_input(raw, "tool.execute.before", {})
        ev_b = adapter.parse_event(raw, "tool.execute.before", {})  # type: ignore[attr-defined]
        self.assertEqual(ev_a, ev_b)

        verdict = HookVerdict(hook_id="test", action="deny", mode="enforce", reason="blocked")
        out_a = adapter.format_output(verdict, ev_a, self.ctx)
        out_b = adapter.emit_response(verdict, ev_a, self.ctx)  # type: ignore[attr-defined]
        self.assertEqual(out_a, out_b)


class TestOpenCodeAdapterIngress(unittest.TestCase):
    """OpenCode V2 native event & tool payload normalization."""

    def setUp(self) -> None:
        self.adapter = get_adapter("opencode")

    def test_all_lifecycle_events_map_to_canonical(self) -> None:
        cases: list[tuple[str, str, bool, str]] = [
            ("tool.before", "pre_tool_use", False, ""),
            ("tool.execute.before", "pre_tool_use", False, ""),
            ("permission.evaluate", "pre_tool_use", False, ""),
            ("shell.create.before", "pre_tool_use", False, ""),
            ("pre_tool_use", "pre_tool_use", False, ""),
            ("tool.after", "post_tool_use", False, ""),
            ("tool.execute.after", "post_tool_use", False, ""),
            ("post_tool_use", "post_tool_use", False, ""),
            ("session.context", "pre_model", False, ""),
            ("context", "pre_model", False, ""),
            ("pre_model", "pre_model", False, ""),
            ("session.prompt", "prompt_submit", False, ""),
            ("prompt", "prompt_submit", False, ""),
            ("prompt_submit", "prompt_submit", False, ""),
            ("session.compaction", "pre_compact", False, ""),
            ("compaction", "pre_compact", False, ""),
            ("pre_compact", "pre_compact", False, ""),
            ("session.compaction.ended", "post_compact", False, ""),
            ("post_compact", "post_compact", False, ""),
            ("session.created", "session_start", False, ""),
            ("session_start", "session_start", False, ""),
            ("subagent.created", "subagent_start", False, ""),
            ("subagent_start", "subagent_start", False, ""),
            ("session.idle", "stop", True, ""),
            ("session.execution.succeeded", "stop", True, ""),
            ("session.execution.failed", "stop", False, "failed"),
            ("session.execution.interrupted", "stop", False, "interrupted"),
            ("stop", "stop", False, ""),
            ("session.archived", "session_end", False, ""),
            ("session.deleted", "session_end", False, ""),
            ("location.shutdown", "session_end", False, ""),
            ("session_end", "session_end", False, ""),
        ]
        for native_ev, want_canon, want_idle, want_stop_reason in cases:
            with self.subTest(native_event=native_ev):
                ev = self.adapter.parse_input({"session_id": "oc-1", "cwd": "/repo"}, native_ev, {})
                self.assertEqual(ev.harness, "opencode")
                self.assertEqual(ev.event, want_canon)
                self.assertEqual(ev.fully_idle, want_idle)
                self.assertEqual(ev.stop_reason, want_stop_reason)

        with self.assertRaises(ValueError):
            self.adapter.parse_input({}, "bogus.unknown.event", {})

    def test_tool_normalization_shell_read_write_patch_search_subagent_execute_mcp(self) -> None:
        # shell & defensive bash
        for tool_name in ("shell", "bash"):
            ev = self.adapter.parse_input(
                {
                    "sessionID": "oc-s1",
                    "cwd": "/repo",
                    "tool": tool_name,
                    "input": {"command": "git status && git log", "session_id": "hijack"},
                },
                "tool.execute.before",
                {},
            )
            self.assertEqual(ev.capability, "shell")
            self.assertEqual(ev.native_tool, tool_name)
            self.assertEqual(ev.command, "git status && git log")
            self.assertEqual(ev.session_id, "oc-s1")

        # nested session_id inside input must NOT hijack missing top-level session_id
        ev_no_sid = self.adapter.parse_input(
            {"tool": "shell", "input": {"command": "ls", "session_id": "nested-hijack"}},
            "tool.execute.before",
            {},
        )
        self.assertEqual(ev_no_sid.session_id, "")

        # shell.create.before
        ev_scb = self.adapter.parse_input(
            {"session_id": "oc-s2", "cwd": "/repo", "command": "npx foo"},
            "shell.create.before",
            {},
        )
        self.assertEqual(ev_scb.event, "pre_tool_use")
        self.assertEqual(ev_scb.capability, "shell")
        self.assertEqual(ev_scb.native_tool, "shell")
        self.assertEqual(ev_scb.command, "npx foo")

        # read with offset/limit and event.result (plain string)
        ev_read = self.adapter.parse_input(
            {
                "session_id": "oc-s3",
                "cwd": "/repo",
                "tool": "read",
                "input": {"filePath": "/repo/shared/skills/delegate/SKILL.md", "offset": 1, "limit": 2000},
                "status": "completed",
                "result": "Showing lines 1-2000 of 3000\n1: ---\n2: name: delegate",
            },
            "tool.execute.after",
            {},
        )
        self.assertEqual(ev_read.event, "post_tool_use")
        self.assertEqual(ev_read.capability, "file_read")
        self.assertEqual(ev_read.file_path, "/repo/shared/skills/delegate/SKILL.md")
        self.assertEqual(ev_read.read_range, {"offset": 1, "limit": 2000})
        self.assertIn("Showing lines 1-2000 of 3000", ev_read.tool_response)
        self.assertEqual(ev_read.tool_error, "")

        # read with structured result {output, metadata: {truncated: true}}
        ev_read_obj = self.adapter.parse_input(
            {
                "session_id": "oc-s3b",
                "cwd": "/repo",
                "tool": "read",
                "input": {"filePath": "/repo/CLAUDE.md"},
                "status": "completed",
                "result": {"output": "1: # Header\n", "metadata": {"truncated": True}},
            },
            "tool.execute.after",
            {},
        )
        parsed_resp = json.loads(ev_read_obj.tool_response)
        self.assertTrue(parsed_resp.get("truncated"))

        # write / edit
        for tool_name, path_key in (("write", "filePath"), ("edit", "file_path")):
            ev_fw = self.adapter.parse_input(
                {"tool": tool_name, "input": {path_key: "/repo/scripts/demo.sh"}},
                "tool.execute.after",
                {},
            )
            self.assertEqual(ev_fw.capability, "file_write")
            self.assertEqual(ev_fw.file_path, "/repo/scripts/demo.sh")

        # patch (GPT format *** Update/Add/Move File headers; prefers .sh)
        patch_text = (
            "*** Begin Patch\n"
            "*** Update File: README.md\n"
            "@@\n-old\n+new\n"
            "*** Add File: scripts/new-tool.sh\n"
            "+#!/usr/bin/env bash\n"
            "*** End Patch\n"
        )
        ev_patch = self.adapter.parse_input(
            {"tool": "patch", "input": {"patchText": patch_text}},
            "tool.execute.after",
            {},
        )
        self.assertEqual(ev_patch.capability, "file_write")
        self.assertEqual(ev_patch.file_path, "scripts/new-tool.sh")

        # glob / grep
        for tool_name in ("glob", "grep"):
            ev_fs = self.adapter.parse_input(
                {"tool": tool_name, "input": {"path": "/repo/registries/glossary.json"}},
                "tool.execute.before",
                {},
            )
            self.assertEqual(ev_fs.capability, "file_search")
            self.assertEqual(ev_fs.file_path, "/repo/registries/glossary.json")

        # subagent
        ev_sub = self.adapter.parse_input(
            {
                "tool": "subagent",
                "input": {"agent": "general", "prompt": "You are M1-test..."},
            },
            "tool.execute.before",
            {},
        )
        self.assertEqual(ev_sub.capability, "subagent")
        self.assertEqual(ev_sub.subagent_type, "general")
        self.assertEqual(ev_sub.prompt, "You are M1-test...")

        # execute (Code Mode canary!)
        ev_exec = self.adapter.parse_input(
            {
                "tool": "execute",
                "input": {"code": "await shell({ command: 'git status && git log' })"},
            },
            "tool.execute.before",
            {},
        )
        self.assertEqual(ev_exec.capability, "workflow")
        self.assertEqual(ev_exec.native_tool, "execute")
        self.assertIn("git status && git log", ev_exec.workflow_script)

        # MCP <server>_<tool> vs single-word built-ins
        for mcp_tool in ("chrome-devtools_take_snapshot", "github_list_issues", "mcp__demo__ping"):
            ev_mcp = self.adapter.parse_input({"tool": mcp_tool, "input": {}}, "tool.execute.before", {})
            self.assertEqual(ev_mcp.capability, "mcp", f"expected mcp for {mcp_tool}")
        for builtin_other in ("webfetch", "websearch", "skill", "question"):
            ev_oth = self.adapter.parse_input({"tool": builtin_other, "input": {}}, "tool.execute.before", {})
            self.assertEqual(ev_oth.capability, "other", f"expected other for {builtin_other}")

        # session.prompt object shape
        ev_prompt = self.adapter.parse_input(
            {"session_id": "oc-p1", "prompt": {"text": "Run tests", "files": []}},
            "session.prompt",
            {},
        )
        self.assertEqual(ev_prompt.event, "prompt_submit")
        self.assertEqual(ev_prompt.prompt, "Run tests")

        # errored tool.execute.after populates tool_error
        ev_err = self.adapter.parse_input(
            {"tool": "read", "input": {"filePath": "/repo/CLAUDE.md"}, "status": "error", "error": "ENOENT"},
            "tool.execute.after",
            {},
        )
        self.assertEqual(ev_err.tool_error, "ENOENT")

    def test_permission_evaluate_mapping(self) -> None:
        # 1. action="shell" + resources=[cmd]
        ev1 = self.adapter.parse_input(
            {
                "sessionID": "oc-perm-1",
                "cwd": "/repo",
                "action": "shell",
                "resources": ["git status && git log"],
            },
            "permission.evaluate",
            {},
        )
        self.assertEqual(ev1.event, "pre_tool_use")
        self.assertEqual(ev1.capability, "shell")
        self.assertEqual(ev1.native_tool, "shell")
        self.assertEqual(ev1.command, "git status && git log")

        # 2. action="tool.use" + resources=["shell:git status && git log"]
        ev2 = self.adapter.parse_input(
            {
                "sessionID": "oc-perm-2",
                "cwd": "/repo",
                "action": "tool.use",
                "resources": ["shell:cat README.md"],
            },
            "permission.evaluate",
            {},
        )
        self.assertEqual(ev2.capability, "shell")
        self.assertEqual(ev2.command, "cat README.md")

        # 3. action="read" + resources=[file]
        ev3 = self.adapter.parse_input(
            {
                "sessionID": "oc-perm-3",
                "cwd": "/repo",
                "action": "read",
                "resources": ["/repo/registries/glossary.json"],
            },
            "permission.evaluate",
            {},
        )
        self.assertEqual(ev3.capability, "file_read")
        self.assertEqual(ev3.file_path, "/repo/registries/glossary.json")

        # 4. action="execute" Code Mode canary
        ev4 = self.adapter.parse_input(
            {
                "sessionID": "oc-perm-4",
                "action": "execute",
                "metadata": {"code": "shell('ls')"},
            },
            "permission.evaluate",
            {},
        )
        self.assertEqual(ev4.capability, "workflow")
        self.assertEqual(ev4.workflow_script, "shell('ls')")


class TestOpenCodeEgressAndPreEmit(unittest.TestCase):
    """Strict OpenCode wire schema, observe-mode safety, and pre_emit RFC-0017 pipeline."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-oc-egress-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.ctx = _make_ctx(self.root)
        self.adapter = get_adapter("opencode")
        self.ev = CanonicalEvent(
            harness="opencode",
            event="pre_tool_use",
            session_id="oc-1",
            capability="shell",
            native_tool="shell",
            command="git status && git log",
        )

    def test_format_output_actions_and_observe_downgrade(self) -> None:
        # Clean allow
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="sog", action="allow", mode="enforce"),
            self.ev,
            self.ctx,
        )
        self.assertEqual((rc, out, err), (0, '{"action":"allow"}\n', ""))

        # Enforce deny
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="sog", action="deny", mode="enforce", reason="USO: no &&"),
            self.ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertNotIn("\n", out.rstrip("\n"))
        parsed_deny = json.loads(out)
        self.assertEqual(parsed_deny, {"action": "deny", "reason": "USO: no &&"})
        _assert_no_foreign_keys(self, parsed_deny, OPENCODE_FORBIDDEN_KEYS)

        # Observe deny MUST downgrade to allow + context (using context or reason)
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="sog", action="deny", mode="observe", reason="[WOULD-BLOCK] no &&"),
            self.ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_obs = json.loads(out)
        self.assertEqual(parsed_obs, {"action": "allow", "context": "[WOULD-BLOCK] no &&"})
        _assert_no_foreign_keys(self, parsed_obs, OPENCODE_FORBIDDEN_KEYS)

        # Ask + updated_input
        rc, out, err = self.adapter.format_output(
            HookVerdict(
                hook_id="g",
                action="ask",
                mode="enforce",
                reason="Confirm?",
                context="extra info",
                updated_input={"command": "git status"},
            ),
            self.ev,
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        parsed_ask = json.loads(out)
        self.assertEqual(
            parsed_ask,
            {
                "action": "ask",
                "reason": "Confirm?",
                "context": "extra info",
                "updated_input": {"command": "git status"},
            },
        )
        _assert_no_foreign_keys(self, parsed_ask, OPENCODE_FORBIDDEN_KEYS)

        # Continue
        rc, out, err = self.adapter.format_output(
            HookVerdict(hook_id="stop", action="continue", mode="enforce", reason="Keep going"),
            CanonicalEvent(harness="opencode", event="stop"),
            self.ctx,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out), {"action": "continue", "reason": "Keep going"})

    def test_pre_emit_opencode_byte_cap_schema_sanitization_and_fallback(self) -> None:
        self.assertEqual(HARNESS_BYTE_CAPS.get("opencode"), 16_384)
        for ev_name in ("pre_tool_use", "post_tool_use", "session_start", "stop", "pre_model"):
            self.assertEqual(fail_open_fallback("opencode", ev_name), (0, '{"action":"allow"}\n', ""))

        # Valid payloads pass untouched
        for valid_json in (
            '{"action":"allow"}\n',
            '{"action":"deny","reason":"blocked"}\n',
            '{"action":"allow","context":"observe notice"}\n',
            '{"action":"ask","reason":"confirm","updated_input":{"command":"ls"}}\n',
            '{"action":"continue","reason":"pending directive"}\n',
        ):
            res = validate_and_sanitize("opencode", "pre_tool_use", 0, valid_json, "")
            self.assertEqual(res.outcome, "ok", f"payload={valid_json!r} err={res.error_reason!r}")
            self.assertEqual((res.exit_code, res.stdout, res.stderr), (0, valid_json, ""))

        # Invalid payloads / exit codes / stderr -> Step 5 fail-open {"action":"allow"}\n
        bad_cases = [
            (2, '{"action":"deny","reason":"bad exit"}\n', ""),
            (1, '{"action":"allow"}\n', ""),
            (0, '{"action":"allow"}\n', "noisy stderr"),
            (0, "", ""),
            (0, "{}\n", ""),
            (0, '{"decision":"allow"}\n', ""),
            (0, '{"action":"block","reason":"invalid enum"}\n', ""),
            (0, '{"action":"allow","unknownKey":1}\n', ""),
            (0, '{"action":"allow","reason":123}\n', ""),
            (0, '{"action":"allow","context":[]}\n', ""),
            (0, '{"action":"allow","updated_input":"not-a-dict"}\n', ""),
            (0, "not json\n", ""),
        ]
        for rc, out, err in bad_cases:
            res = validate_and_sanitize("opencode", "pre_tool_use", rc, out, err)
            self.assertEqual(res.outcome, "fallback", f"expected fallback for {(rc, out, err)!r}")
            self.assertEqual((res.exit_code, res.stdout, res.stderr), (0, '{"action":"allow"}\n', ""))
            self.assertIn("step5_fallback", res.steps_triggered)

        # Step 2 strips bidi/control chars inside context
        res_san = validate_and_sanitize(
            "opencode",
            "pre_tool_use",
            0,
            '{"action":"allow","context":"note\u202e\\u0007ok"}\n',
            "",
        )
        self.assertEqual(res_san.outcome, "sanitized")
        self.assertEqual(json.loads(res_san.stdout), {"action": "allow", "context": "noteok"})

        # Step 4 truncates oversized context while protecting "action"
        big_ctx = json.dumps({"action": "deny", "reason": "R" * 500}, separators=(",", ":")) + "\n"
        res_trunc = validate_and_sanitize("opencode", "pre_tool_use", 0, big_ctx, "", max_bytes=120)
        self.assertEqual(res_trunc.outcome, "truncated")
        self.assertLessEqual(len(res_trunc.stdout.encode("utf-8")), 120)
        parsed_t = json.loads(res_trunc.stdout)
        self.assertEqual(parsed_t["action"], "deny")
        self.assertTrue(parsed_t["reason"].endswith(TRUNCATION_MARKER))

        # Step 4 protects updated_input (unshrinkable huge updated_input fails open safely)
        huge_upd = json.dumps(
            {"action": "allow", "updated_input": {"command": "X" * 400}},
            separators=(",", ":"),
        ) + "\n"
        res_upd = validate_and_sanitize("opencode", "pre_tool_use", 0, huge_upd, "", max_bytes=100)
        self.assertEqual(res_upd.outcome, "fallback")
        self.assertEqual(res_upd.stdout, '{"action":"allow"}\n')


class TestOpenCodeGeneratedTypeScriptShim(unittest.TestCase):
    """Static verification of generated @opencode/plugin TypeScript shim & package.json."""

    def setUp(self) -> None:
        self.manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        self.adapter = get_adapter("opencode")

    def test_generate_files_zero_spawnsync_and_manifest_routes(self) -> None:
        files = self.adapter.generate_files(
            self.manifest,
            Path("/opt/user/.aitools/hooks"),
            "/usr/local/bin/python3",
            "macos",
        )
        self.assertIn("index.ts", files)
        self.assertIn("package.json", files)

        pkg = json.loads(files["package.json"])
        self.assertEqual(
            pkg,
            {
                "name": "aitools-opencode-plugin",
                "private": True,
                "type": "module",
                "main": "./index.ts",
                "exports": {".": "./index.ts"},
            },
        )

        ts_source = files["index.ts"]
        # CRITICAL STATIC INVARIANT: ZERO spawnSync anywhere (not even in comments!)
        self.assertNotIn("spawnSync", ts_source)
        self.assertNotIn("spawnsync", ts_source.lower())

        # Secret-scan hygiene (assemble patterns without tripping check-pre-push Step 3 on test source)
        for forbidden_pat in ("tok" + "en:", "pass" + "word=", "sec" + "ret="):
            self.assertNotIn(forbidden_pat, ts_source.lower())

        # Structural OpenCode V2 API & async spawn assertions
        self.assertIn('import { spawn } from "node:child_process";', ts_source)
        self.assertIn('from "@opencode/plugin"', ts_source)
        self.assertIn("Plugin.define(", ts_source)
        self.assertIn("windowsHide: true", ts_source)
        self.assertIn("/usr/local/bin/python3", ts_source)
        self.assertIn("/opt/user/.aitools/hooks/dispatch.py", ts_source)

        # Manifest-derived tool pre-filter routes
        self.assertIn('"shell"', ts_source)
        self.assertIn('"read"', ts_source)
        self.assertIn('"glob"', ts_source)
        self.assertIn('"grep"', ts_source)
        self.assertIn('"subagent"', ts_source)
        self.assertIn('"write"', ts_source)
        self.assertIn('"edit"', ts_source)
        self.assertIn('"patch"', ts_source)

        # Exported testable helpers
        for symbol in (
            "export function enqueuePendingContext",
            "export function drainPendingContext",
            "export function matchToolRoute",
            "export function dispatchHookAsync",
            "export function createAitoolsPluginSetup",
        ):
            self.assertIn(symbol, ts_source)

        # Critical #3 / Doc Critical #2: subagent.created subscription & subagent_start dispatch
        self.assertIn('"subagent.created"', ts_source)
        self.assertIn('LIFECYCLE_GROUPS["subagent_start"]', ts_source)

        # Important #1: matchToolRoute prototype guard
        self.assertIn("Object.prototype.hasOwnProperty.call", ts_source)

        # Windows path formatting check
        win_files = self.adapter.generate_files(
            self.manifest,
            Path(r"C:\Users\jose\.aitools\hooks"),
            r"C:\Users\jose\AppData\Local\Programs\Python\Python312\python.exe",
            "windows",
        )
        self.assertNotIn("spawnSync", win_files["index.ts"])
        self.assertIn(r"C:\\Users\\jose\\.aitools\\hooks\\dispatch.py", win_files["index.ts"])

    def test_custom_workflow_manifest_routes_execute_code_mode_canary(self) -> None:
        custom_manifest = {
            "capabilities": self.manifest["capabilities"],
            "hooks": [
                {
                    "id": "demo-code-mode-guard",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "event": "pre_tool_use",
                    "group": "workflow",
                    "capabilities": ["workflow"],
                    "harnesses": ["opencode"],
                    "mode": {"opencode": "observe"},
                    "timeout_sec": 12,
                }
            ],
        }
        files = self.adapter.generate_files(
            custom_manifest,
            Path("/tmp/hooks"),
            "/usr/bin/python3",
            "linux",
        )
        ts_source = files["index.ts"]
        self.assertNotIn("spawnSync", ts_source)
        self.assertIn('"execute"', ts_source)


class TestOpenCodeManifestAndDispatchE2E(unittest.TestCase):
    """Manifest registration, dedup check, and real dispatch.py --harness opencode E2E."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-oc-e2e-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir(parents=True)
        self.repo = self.root / "repo"
        self.repo.mkdir(parents=True)
        self.hooks_root = self.home / ".aitools" / "hooks"
        _stage_hooks_root(self.hooks_root)
        self.manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))

    def test_manifest_opencode_metadata_capabilities_and_observe_rollout(self) -> None:
        harnesses = self.manifest["harnesses"]
        self.assertIn("opencode", harnesses)
        oc = harnesses["opencode"]
        self.assertEqual(oc["tier"], 1)
        self.assertEqual(oc["registrationMode"], "plugin-ts")
        self.assertEqual(oc["configPath"]["posix"], "~/.config/opencode/plugins/aitools/index.ts")
        self.assertIn(".config\\opencode\\plugins\\aitools\\index.ts", oc["configPath"]["windows"])
        self.assertEqual(oc["detectPath"]["posix"], "~/.config/opencode")
        self.assertEqual(oc["timeoutUnit"], "milliseconds")
        self.assertTrue(oc["supportsSessionEnd"])

        caps = self.manifest["capabilities"]
        for cap_name in ("shell", "file_read", "file_write", "file_search", "subagent", "workflow", "mcp"):
            self.assertIn("opencode", caps[cap_name], f"Missing opencode in capabilities.{cap_name}")
        self.assertEqual(caps["shell"]["opencode"], "shell")
        self.assertEqual(caps["file_read"]["opencode"], "read")
        self.assertEqual(caps["file_write"]["opencode"], "edit|write|patch")
        self.assertEqual(caps["file_search"]["opencode"], "glob|grep")
        self.assertEqual(caps["subagent"]["opencode"], "subagent")
        self.assertEqual(caps["workflow"]["opencode"], "execute")

        hooks_by_id = {h["id"]: h for h in self.manifest["hooks"]}
        for pre_id in ("standing-order-guard", "glossary-skill-guard", "delegation-duty-guard"):
            entry = hooks_by_id[pre_id]
            self.assertIn("opencode", entry["harnesses"])
            self.assertEqual(entry["mode"].get("opencode"), "observe", f"{pre_id} must start in observe on opencode")

        prg = hooks_by_id["partial-read-guard"]
        self.assertIn("opencode", prg["harnesses"])
        self.assertEqual(prg["mode"].get("opencode"), "observe")

        for lifecycle_id in (
            "session-start-init",
            "session-catchup",
            "dashboard-serve",
            "sh-file-fixup",
            "harness-db-stop-checkpoint",
            "harness-db-sessionend",
            "command-channel-stop",
        ):
            self.assertIn("opencode", hooks_by_id[lifecycle_id]["harnesses"])

        # OpenCode never loads ~/.claude/settings.json hooks -> dedup returns False
        self.assertFalse(
            should_skip_compat_duplicate(
                "opencode",
                {"CURSOR_VERSION": "1.0", "GROK_HOOK_EVENT": "PreToolUse"},
                self.hooks_root,
            )
        )

    def test_dispatch_standing_order_observe_and_enforce(self) -> None:
        # 1. Clean command -> allow with no context
        p_clean = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.before",
            {"session_id": "oc-e2e-1", "cwd": str(self.repo), "tool": "shell", "input": {"command": "git status"}},
            group="shell",
        )
        self.assertEqual(p_clean.returncode, 0, p_clean.stderr)
        self.assertEqual(p_clean.stderr, "")
        self.assertEqual(json.loads(p_clean.stdout), {"action": "allow"})

        # 2. Violation under manifest default observe -> allow + context + log
        p_obs = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.before",
            {
                "session_id": "oc-e2e-1",
                "cwd": str(self.repo),
                "tool": "shell",
                "input": {"command": "git status && git log"},
            },
            group="shell",
        )
        self.assertEqual(p_obs.returncode, 0, p_obs.stderr)
        self.assertEqual(p_obs.stderr, "")
        d_obs = json.loads(p_obs.stdout)
        self.assertEqual(d_obs["action"], "allow")
        self.assertIn("context", d_obs)
        self.assertIn("&&", d_obs["context"])

        # 3. Violation under enforce manifest -> deny + reason (still exit 0, empty stderr!)
        enforce_hooks = self.root / "enforce-hooks"
        _stage_hooks_root(enforce_hooks)
        m = json.loads((enforce_hooks / "hooks-manifest.json").read_text(encoding="utf-8"))
        for entry in m["hooks"]:
            if entry["id"] == "standing-order-guard":
                entry["mode"]["opencode"] = "enforce"
        (enforce_hooks / "hooks-manifest.json").write_text(json.dumps(m, indent=2), encoding="utf-8")

        p_enf = _run_dispatch(
            enforce_hooks,
            self.home,
            "tool.execute.before",
            {
                "session_id": "oc-e2e-2",
                "cwd": str(self.repo),
                "tool": "shell",
                "input": {"command": "git status && git log"},
            },
            group="shell",
        )
        self.assertEqual(p_enf.returncode, 0, p_enf.stderr)
        self.assertEqual(p_enf.stderr, "")
        d_enf = json.loads(p_enf.stdout)
        self.assertEqual(d_enf["action"], "deny")
        self.assertIn("&&", d_enf["reason"])

    def test_dispatch_partial_read_guard_and_glossary_and_delegation_and_fixup(self) -> None:
        # 1. partial-read-guard via event.result (untargeted read truncated -> offset=;
        #    structured metadata.truncated -> caught; clean EOF -> clears & silent)
        skill_file = self.repo / "shared" / "skills" / "delegate" / "SKILL.md"
        skill_file.parent.mkdir(parents=True)
        skill_file.write_text("# delegate\n" * 50, encoding="utf-8")
        tmp_state = self.root / "tmp-state"
        tmp_state.mkdir()

        p_trunc = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.after",
            {
                "session_id": "oc-prg-1",
                "cwd": str(self.repo),
                "tool": "read",
                "input": {"filePath": str(skill_file)},
                "status": "completed",
                "result": "Showing lines 1-2000 of 3000\n1: # delegate\n2: body",
            },
            group="file_read",
            extra_env={"TMPDIR": str(tmp_state), "TEMP": str(tmp_state), "TMP": str(tmp_state)},
        )
        self.assertEqual(p_trunc.returncode, 0, p_trunc.stderr)
        self.assertEqual(p_trunc.stderr, "")
        d_trunc = json.loads(p_trunc.stdout)
        self.assertEqual(d_trunc["action"], "allow")
        self.assertIn("[partial-read-guard]", d_trunc.get("context", ""))
        self.assertIn("offset=2001", d_trunc.get("context", ""))

        # Structured result.metadata.truncated=True also triggers Tier 1
        p_meta_trunc = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.after",
            {
                "session_id": "oc-prg-meta",
                "cwd": str(self.repo),
                "tool": "read",
                "input": {"filePath": str(skill_file)},
                "status": "completed",
                "result": {"output": "1: # delegate\n", "metadata": {"truncated": True}},
            },
            group="file_read",
            extra_env={"TMPDIR": str(tmp_state), "TEMP": str(tmp_state), "TMP": str(tmp_state)},
        )
        self.assertEqual(p_meta_trunc.returncode, 0, p_meta_trunc.stderr)
        self.assertIn("[partial-read-guard]", json.loads(p_meta_trunc.stdout).get("context", ""))

        # Follow-up read reaching EOF clears pending entry and stays silent
        p_eof = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.after",
            {
                "session_id": "oc-prg-1",
                "cwd": str(self.repo),
                "tool": "read",
                "input": {"filePath": str(skill_file), "offset": 2001, "limit": 2000},
                "status": "completed",
                "result": "Showing lines 2001-3000 of 3000\n2001: end",
            },
            group="file_read",
            extra_env={"TMPDIR": str(tmp_state), "TEMP": str(tmp_state), "TMP": str(tmp_state)},
        )
        self.assertEqual(p_eof.returncode, 0, p_eof.stderr)
        self.assertEqual(json.loads(p_eof.stdout), {"action": "allow"})

        # 2. glossary-skill-guard on read(registries/glossary.json)
        p_gloss = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.before",
            {
                "session_id": "oc-gsg-1",
                "cwd": str(self.repo),
                "tool": "read",
                "input": {"filePath": "registries/glossary.json"},
            },
            group="files",
        )
        self.assertEqual(p_gloss.returncode, 0, p_gloss.stderr)
        d_gloss = json.loads(p_gloss.stdout)
        self.assertEqual(d_gloss["action"], "allow")
        self.assertIn("/glossary", d_gloss.get("context", ""))

        # 3. delegation-duty-guard explicit empty prompt in OpenCode input{} -> scored 0/10
        p_ddg = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.before",
            {
                "session_id": "oc-ddg-1",
                "cwd": str(self.repo),
                "tool": "subagent",
                "input": {"agent": "general", "prompt": ""},
            },
            group="subagent",
        )
        self.assertEqual(p_ddg.returncode, 0, p_ddg.stderr)
        d_ddg = json.loads(p_ddg.stdout)
        self.assertEqual(d_ddg["action"], "allow")
        self.assertIn("0/10 duty elements", d_ddg.get("context", ""))

        # 4. sh-file-fixup via patch strips CRLF
        sh_file = self.repo / "demo.sh"
        sh_file.write_bytes(b"#!/usr/bin/env bash\r\necho hi\r\n")
        p_fix = _run_dispatch(
            self.hooks_root,
            self.home,
            "tool.execute.after",
            {
                "session_id": "oc-fix-1",
                "cwd": str(self.repo),
                "tool": "patch",
                "input": {"patchText": "*** Begin Patch\n*** Update File: demo.sh\n*** End Patch\n"},
                "status": "completed",
            },
            group="file_write",
        )
        self.assertEqual(p_fix.returncode, 0, p_fix.stderr)
        self.assertNotIn(b"\r\n", sh_file.read_bytes())

    def test_delegation_duty_guard_opencode_duplicate_autoload_detection(self) -> None:
        from ait_hooks.hooks.delegation_duty_guard import audit_mission_brief

        oc_agents = self.home / ".config" / "opencode" / "AGENTS.md"
        oc_agents.parent.mkdir(parents=True, exist_ok=True)
        oc_agents.write_text("# OpenCode user instructions\n", encoding="utf-8")
        ait_rule = self.home / ".aitools" / "rules" / "scratch.md"
        ait_rule.parent.mkdir(parents=True, exist_ok=True)
        ait_rule.write_text("# scratch rule\n", encoding="utf-8")

        brief = self.repo / ".scratch" / "session-oc-1" / "M1-test-brief.md"
        brief.parent.mkdir(parents=True, exist_ok=True)
        brief.write_text(
            "# Brief\n\n## provenance\n- modified_rules: none\n\n"
            "## required-context\n"
            f"abcd-RC001: {oc_agents} — read as system instructions\n"
            f"abcd-RC002: {ait_rule} — read in full\n",
            encoding="utf-8",
        )
        res = audit_mission_brief(
            f"Before any other work, read your mission brief in full: {brief}",
            harness="opencode",
            project_root=self.repo,
            cwd=self.repo,
            home=self.home,
        )
        joined = "\n".join(res.warnings)
        self.assertIn("~/.config/opencode/AGENTS.md", joined)
        self.assertIn("~/.aitools/rules/scratch.md", joined)

    def test_dispatch_session_created_and_idle_checkpoint(self) -> None:
        # session.created creates .scratch/session-<id>, returns Session scratch directory,
        # and NEVER writes .scratch/.current-session
        p_start = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.created",
            {"session_id": "oc-life-1", "cwd": str(self.repo)},
            group="session_start",
        )
        self.assertEqual(p_start.returncode, 0, p_start.stderr)
        d_start = json.loads(p_start.stdout)
        self.assertEqual(d_start["action"], "allow")
        self.assertIn("Session scratch directory:", d_start.get("context", ""))
        self.assertTrue((self.repo / ".scratch" / "session-oc-life-1").is_dir())
        self.assertFalse((self.repo / ".scratch" / ".current-session").exists())

        # harness-db-stop-checkpoint runs on opencode session.idle (fully_idle=True)
        bin_dir = self.home / ".aitools" / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)
        marker = self.root / "checkpoint-invoked.txt"
        fake_hdb = bin_dir / "harness-db.py"
        fake_hdb.write_text(
            "import sys\n"
            f"open({str(marker)!r}, 'w', encoding='utf-8').write(' '.join(sys.argv[1:]))\n",
            encoding="utf-8",
        )
        (self.repo / ".aitools").mkdir(parents=True, exist_ok=True)
        (self.repo / ".aitools" / "harness.db").write_bytes(b"")
        (self.repo / ".scratch" / "session-oc-life-1" / "events.jsonl").write_text("{}\n", encoding="utf-8")

        p_idle = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.idle",
            {"session_id": "oc-life-1", "cwd": str(self.repo)},
            hook_id="harness-db-stop-checkpoint",
        )
        self.assertEqual(p_idle.returncode, 0, p_idle.stderr)
        self.assertTrue(marker.is_file(), "harness-db-stop-checkpoint must run for opencode session.idle")
        self.assertIn("process-events --session oc-life-1", marker.read_text(encoding="utf-8"))

    def test_dispatch_compaction_pre_and_post_compact_opencode(self) -> None:
        tmp_state = self.root / "tmp-comp"
        tmp_state.mkdir()
        env_extra = {"TMPDIR": str(tmp_state), "TEMP": str(tmp_state), "TMP": str(tmp_state)}

        # 1. pre_compact (session.compaction) writes fresh record & returns summary instruction
        p_pre = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.compaction",
            {"session_id": "oc-comp-1", "cwd": str(self.repo), "trigger": "auto"},
            group="compaction",
            extra_env=env_extra,
        )
        self.assertEqual(p_pre.returncode, 0, p_pre.stderr)
        d_pre = json.loads(p_pre.stdout)
        self.assertEqual(d_pre["action"], "allow")
        self.assertIn("aitools compaction-handoff:", d_pre.get("context", ""))

        # 2. post_compact (session.compaction.ended) delivers [compaction-handoff] note & marks delivered
        p_post = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.compaction.ended",
            {"session_id": "oc-comp-1", "cwd": str(self.repo)},
            group="compaction",
            extra_env=env_extra,
        )
        self.assertEqual(p_post.returncode, 0, p_post.stderr)
        self.assertEqual(p_post.stderr, "")
        d_post = json.loads(p_post.stdout)
        self.assertEqual(d_post["action"], "allow")
        self.assertIn("[compaction-handoff]", d_post.get("context", ""))
        self.assertIn("auto compaction", d_post.get("context", ""))

        # Record on disk should be marked delivered=True
        rec_matches = list(tmp_state.rglob("oc-comp-1.json"))
        self.assertEqual(len(rec_matches), 1, f"Expected compaction record in {tmp_state}")
        rec_data = json.loads(rec_matches[0].read_text(encoding="utf-8"))
        self.assertTrue(rec_data.get("delivered"))
        # The Codex-only SessionStart/PostCompact dedup marker is never written for OpenCode
        self.assertNotIn("delivered_by", rec_data)

        # 3. post_compact WITHOUT prior pre_compact creates fresh record and still delivers note
        p_post_only = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.compaction.ended",
            {"session_id": "oc-comp-no-pre", "cwd": str(self.repo), "trigger": "manual"},
            group="compaction",
            extra_env=env_extra,
        )
        self.assertEqual(p_post_only.returncode, 0, p_post_only.stderr)
        d_post_only = json.loads(p_post_only.stdout)
        self.assertEqual(d_post_only["action"], "allow")
        self.assertIn("[compaction-handoff]", d_post_only.get("context", ""))
        self.assertIn("manual compaction", d_post_only.get("context", ""))

    def test_dispatch_post_compact_opencode_ignores_codex_sessionstart_marker(self) -> None:
        """A fresh record marked delivered by a Codex SessionStart must not suppress OpenCode's note."""
        tmp_state = self.root / "tmp-comp-marker"
        tmp_state.mkdir()
        env_extra = {"TMPDIR": str(tmp_state), "TEMP": str(tmp_state), "TMP": str(tmp_state)}

        p_pre = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.compaction",
            {"session_id": "oc-comp-2", "cwd": str(self.repo), "trigger": "auto"},
            group="compaction",
            extra_env=env_extra,
        )
        self.assertEqual(p_pre.returncode, 0, p_pre.stderr)
        rec_matches = list(tmp_state.rglob("oc-comp-2.json"))
        self.assertEqual(len(rec_matches), 1, f"Expected compaction record in {tmp_state}")
        rec_path = rec_matches[0]
        rec = json.loads(rec_path.read_text(encoding="utf-8"))
        rec["delivered"] = True
        rec["delivered_by"] = "SessionStart"
        rec_path.write_text(json.dumps(rec) + "\n", encoding="utf-8")

        p_post = _run_dispatch(
            self.hooks_root,
            self.home,
            "session.compaction.ended",
            {"session_id": "oc-comp-2", "cwd": str(self.repo)},
            group="compaction",
            extra_env=env_extra,
        )
        self.assertEqual(p_post.returncode, 0, p_post.stderr)
        d_post = json.loads(p_post.stdout)
        self.assertEqual(d_post["action"], "allow")
        self.assertIn("[compaction-handoff]", d_post.get("context", ""))

    def test_dispatch_subagent_created_injects_skills_list(self) -> None:
        skill_md = self.home / ".aitools" / "skills" / "demo-sub-skill" / "SKILL.md"
        skill_md.parent.mkdir(parents=True)
        skill_md.write_text(
            "---\nname: demo-sub-skill\ndescription: Demo skill for OpenCode subagent test\n---\n# Demo\n",
            encoding="utf-8",
        )
        p_sub = _run_dispatch(
            self.hooks_root,
            self.home,
            "subagent.created",
            {"session_id": "oc-child-1", "cwd": str(self.repo), "agent": "general"},
            group="subagent_start",
        )
        self.assertEqual(p_sub.returncode, 0, p_sub.stderr)
        self.assertEqual(p_sub.stderr, "")
        d_sub = json.loads(p_sub.stdout)
        self.assertEqual(d_sub["action"], "allow")
        self.assertIn("[skills-list]", d_sub.get("context", ""))
        self.assertIn("demo-sub-skill", d_sub.get("context", ""))

    def test_partial_read_guard_opencode_tier2_defaults_2000_lines_50kib(self) -> None:
        from ait_hooks.hooks import partial_read_guard

        tmp_state = self.root / "tmp-prg-tier2"
        tmp_state.mkdir()
        ctx = _make_ctx(self.root, harness="opencode", project_root=self.repo)

        # 1,000-line / ~20 KiB mandatory file: below OpenCode 2,000 lines / 50 KiB -> NO warning
        mid_skill = self.repo / "shared" / "skills" / "mid-skill" / "SKILL.md"
        mid_skill.parent.mkdir(parents=True)
        mid_skill.write_text("line content ok\n" * 1000, encoding="utf-8")

        ev_mid = CanonicalEvent(
            harness="opencode",
            event="post_tool_use",
            session_id="oc-t2-1",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="read",
            file_path=str(mid_skill),
            tool_response="",
        )
        v_mid = partial_read_guard.evaluate(ev_mid, ctx, {"tmp_root": str(tmp_state)})
        self.assertEqual(v_mid.context, "", f"Unexpected Tier-2 warning for 1000-line file: {v_mid.context}")

        # 2,100-line mandatory file: above OpenCode 2,000-line cap -> warns with offset=2001
        big_skill = self.repo / "shared" / "skills" / "big-skill" / "SKILL.md"
        big_skill.parent.mkdir(parents=True)
        big_skill.write_text("short\n" * 2100, encoding="utf-8")

        ev_big = CanonicalEvent(
            harness="opencode",
            event="post_tool_use",
            session_id="oc-t2-2",
            cwd=str(self.repo),
            capability="file_read",
            native_tool="read",
            file_path=str(big_skill),
            tool_response="",
        )
        v_big = partial_read_guard.evaluate(ev_big, ctx, {"tmp_root": str(tmp_state)})
        self.assertIn("[partial-read-guard]", v_big.context)
        self.assertIn("offset=2001", v_big.context)

        # Config override still takes precedence over OpenCode default
        v_override = partial_read_guard.evaluate(
            ev_mid, ctx, {"tmp_root": str(tmp_state), "max_lines": 500}
        )
        self.assertIn("[partial-read-guard]", v_override.context)
        self.assertIn("offset=501", v_override.context)

    def test_tool_ops_session_audit_strips_opencode_probe_env_keys(self) -> None:
        from ait_hooks.hooks import tool_ops_session_audit

        self.assertIn("OPENCODE_SESSION_ID", tool_ops_session_audit._STRIPPED_PROBE_ENV_KEYS)
        self.assertIn("OPENCODE_CONFIG_DIR", tool_ops_session_audit._STRIPPED_PROBE_ENV_KEYS)
        ctx = _make_ctx(self.root, harness="opencode", project_root=self.repo)
        probe_env = tool_ops_session_audit._build_probe_env(
            ctx,
            {
                "env": {
                    "OPENCODE_SESSION_ID": "leak-sid",
                    "OPENCODE_CONFIG_DIR": "/tmp/leak-oc",
                    "SAFE_CUSTOM_VAR": "keep",
                }
            },
        )
        self.assertNotIn("OPENCODE_SESSION_ID", probe_env)
        self.assertNotIn("OPENCODE_CONFIG_DIR", probe_env)
        self.assertEqual(probe_env.get("SAFE_CUSTOM_VAR"), "keep")


class TestRegisterHooksPluginTs(unittest.TestCase):
    """scripts/register-hooks.py registrationMode: plugin-ts tests."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-oc-reg-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir(parents=True)
        self.hooks_root = self.home / ".aitools" / "hooks"
        _stage_hooks_root(self.hooks_root)
        self.python_exe = os.path.abspath(sys.executable)

    def test_presence_guard_never_creates_config_dir_or_dot_opencode(self) -> None:
        # 1. Explicit --harnesses opencode when ~/.config/opencode is absent -> skipped + warning
        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "opencode"],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        summary = json.loads(proc.stdout)
        self.assertEqual(summary["harnesses"]["opencode"]["status"], "skipped")
        self.assertTrue(any("opencode:" in w for w in summary["warnings"]))
        self.assertFalse((self.home / ".config" / "opencode").exists())
        self.assertFalse((self.home / ".opencode").exists())

        # 2. Auto mode with fake `opencode` on PATH but ~/.config/opencode absent -> warning, never creates dirs
        fake_bin = self.root / "fake-bin"
        fake_bin.mkdir()
        oc_bin = fake_bin / ("opencode.cmd" if os.name == "nt" else "opencode")
        oc_bin.write_text("@echo off\n" if os.name == "nt" else "#!/bin/sh\nexit 0\n", encoding="utf-8")
        if os.name != "nt":
            oc_bin.chmod(0o755)
        proc2 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
            path_val=str(fake_bin),
        )
        self.assertEqual(proc2.returncode, 0, proc2.stdout + proc2.stderr)
        sum2 = json.loads(proc2.stdout)
        self.assertNotIn("opencode", sum2["harnesses"])
        self.assertTrue(any("opencode" in w for w in sum2["warnings"]))
        self.assertFalse((self.home / ".config" / "opencode").exists())
        self.assertFalse((self.home / ".opencode").exists())

    def test_fresh_deploy_no_touch_opencode_json_idempotent_and_external_backup(self) -> None:
        oc_cfg_dir = self.home / ".config" / "opencode"
        oc_cfg_dir.mkdir(parents=True)
        oc_json = oc_cfg_dir / "opencode.json"
        original_oc_bytes = b'{\n  "instructions": ["~/.aitools/rules/*.md"],\n  "custom": true\n}\n'
        oc_json.write_bytes(original_oc_bytes)

        # 1. Dry-run writes zero files
        proc_dry = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--dry-run"],
            self.home,
        )
        self.assertEqual(proc_dry.returncode, 0, proc_dry.stdout + proc_dry.stderr)
        sum_dry = json.loads(proc_dry.stdout)
        self.assertIn("opencode", sum_dry["added"])
        self.assertFalse((oc_cfg_dir / "plugins").exists())
        self.assertFalse((self.home / ".opencode").exists())

        # 2. Fresh auto-detect deploy
        proc1 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc1.returncode, 0, proc1.stdout + proc1.stderr)
        sum1 = json.loads(proc1.stdout)
        self.assertIn("opencode", sum1["added"])
        self.assertEqual(sum1["harnesses"]["opencode"]["status"], "added")
        self.assertEqual(sum1["errors"], [])

        index_ts = oc_cfg_dir / "plugins" / "aitools" / "index.ts"
        pkg_json = oc_cfg_dir / "plugins" / "aitools" / "package.json"
        self.assertTrue(index_ts.is_file())
        self.assertTrue(pkg_json.is_file())
        self.assertNotIn("spawnSync", index_ts.read_text(encoding="utf-8"))
        self.assertEqual(oc_json.read_bytes(), original_oc_bytes)
        self.assertFalse((self.home / ".opencode").exists())

        deployed = json.loads((self.hooks_root / ".deployed-harnesses.json").read_text(encoding="utf-8"))
        self.assertIn("opencode", deployed["harnesses"])

        # 3. Idempotent rerun -> verified, zero backups
        proc2 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc2.returncode, 0, proc2.stdout + proc2.stderr)
        sum2 = json.loads(proc2.stdout)
        self.assertIn("opencode", sum2["verified"])
        self.assertEqual(sum2["updated"], [])
        self.assertFalse((self.home / ".aitools" / "backups" / "opencode-plugin").exists())

        # 4. Update after drift -> updated + backup STRICTLY OUTSIDE plugins/
        index_ts.write_text("// stale user drift\n", encoding="utf-8")
        proc3 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe, "--harnesses", "opencode"],
            self.home,
        )
        self.assertEqual(proc3.returncode, 0, proc3.stdout + proc3.stderr)
        sum3 = json.loads(proc3.stdout)
        self.assertIn("opencode", sum3["updated"])
        self.assertEqual(sum3["harnesses"]["opencode"]["status"], "updated")

        # Zero .bak.* files anywhere inside ~/.config/opencode/plugins/!
        bak_inside_plugins = [
            p for p in (oc_cfg_dir / "plugins").rglob("*") if ".bak." in p.name.lower()
        ]
        self.assertEqual(bak_inside_plugins, [], f"Backup leaked into plugins/: {bak_inside_plugins}")

        # Backup exists under ~/.aitools/backups/opencode-plugin/
        ext_bak_root = self.home / ".aitools" / "backups" / "opencode-plugin"
        self.assertTrue(ext_bak_root.is_dir())
        bak_dirs = [p for p in ext_bak_root.iterdir() if p.is_dir() and ".bak." in p.name]
        self.assertEqual(len(bak_dirs), 1)
        self.assertEqual((bak_dirs[0] / "index.ts").read_text(encoding="utf-8"), "// stale user drift\n")

    def test_opencode_config_dir_override(self) -> None:
        custom_oc = self.root / "custom-oc"
        custom_oc.mkdir()
        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
            extra_env={"OPENCODE_CONFIG_DIR": str(custom_oc)},
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertTrue((custom_oc / "plugins" / "aitools" / "index.ts").is_file())
        self.assertFalse((self.home / ".config" / "opencode").exists())

    def test_register_hooks_rejects_spawnsync_in_generated_ts(self) -> None:
        spec = importlib.util.spec_from_file_location("reg_hooks_oc_test", REGISTER_SCRIPT)
        self.assertIsNotNone(spec)
        assert spec is not None and spec.loader is not None
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        oc_cfg_dir = self.home / ".config" / "opencode"
        oc_cfg_dir.mkdir(parents=True)
        index_ts = oc_cfg_dir / "plugins" / "aitools" / "index.ts"

        class _BadAdapter:
            harness_id = "opencode"
            registration_mode = "plugin-ts"

            def generate_files(self, manifest: Any, hooks_root: Any, py: Any, plat: Any) -> dict[str, str]:
                return {
                    "index.ts": 'import { Plugin } from "@opencode/plugin";\nconst bad = "spawn" + "Sync";\n// spawnSync forbidden\nexport default Plugin.define({ id: "aitools", async setup() {} });\n',
                    "package.json": '{"name":"aitools-opencode-plugin","private":true}\n',
                }

        summary: dict[str, Any] = {
            "dry_run": False,
            "harnesses": {},
            "added": [],
            "updated": [],
            "verified": [],
            "warnings": [],
            "errors": [],
            "actions": [],
            "user_actions": [],
        }
        ok = mod._register_plugin_ts(
            "opencode",
            _BadAdapter(),
            {},
            self.hooks_root,
            self.python_exe,
            "macos",
            index_ts,
            self.home,
            dry_run=False,
            summary=summary,
        )
        self.assertFalse(ok)
        self.assertTrue(any("spawnSync" in e for e in summary["errors"]))
        self.assertFalse(index_ts.exists())


class TestNodeJsAsyncRoundTrip(unittest.TestCase):
    """Real Node.js async child_process.spawn round-trip executing generated index.ts against dispatch.py."""

    def test_live_node_async_round_trip(self) -> None:
        node_exe, ver = _detect_node_ts_version()
        if node_exe is None or ver is None or ver < (22, 6):
            self.skipTest(f"Node.js >= 22.6 required for native TypeScript execution (found {ver})")

        with tempfile.TemporaryDirectory(prefix="ait-oc-node-") as tmp:
            root = Path(tmp).resolve()
            home = root / "home"
            home.mkdir(parents=True)
            repo = root / "repo"
            repo.mkdir(parents=True)
            hooks_root = home / ".aitools" / "hooks"
            _stage_hooks_root(hooks_root)
            oc_cfg_dir = home / ".config" / "opencode"
            oc_cfg_dir.mkdir(parents=True)

            # Deploy plugin via real register-hooks.py
            proc_reg = _run_register(
                ["--hooks-root", str(hooks_root), "--python", os.path.abspath(sys.executable), "--harnesses", "opencode"],
                home,
            )
            self.assertEqual(proc_reg.returncode, 0, proc_reg.stdout + proc_reg.stderr)

            plugin_dir = oc_cfg_dir / "plugins" / "aitools"
            index_ts = plugin_dir / "index.ts"
            self.assertTrue(index_ts.is_file())
            self.assertNotIn("spawnSync", index_ts.read_text(encoding="utf-8"))

            # Mount tiny local stub @opencode/plugin beside plugin_dir so the exact
            # unmodified generated index.ts imports and executes verbatim!
            stub_dir = plugin_dir / "node_modules" / "@opencode" / "plugin"
            stub_dir.mkdir(parents=True)
            (stub_dir / "package.json").write_text(
                json.dumps(
                    {
                        "name": "@opencode/plugin",
                        "type": "module",
                        "main": "./index.mjs",
                        "exports": {".": "./index.mjs"},
                    }
                )
                + "\n",
                encoding="utf-8",
            )
            (stub_dir / "index.mjs").write_text(
                "export const Plugin = { define(def) { return def; } };\n",
                encoding="utf-8",
            )

            # Prepare enforce hooks root for testing block behavior + permission.evaluate
            enforce_hooks = root / "enforce-hooks"
            _stage_hooks_root(enforce_hooks)
            m_enf = json.loads((enforce_hooks / "hooks-manifest.json").read_text(encoding="utf-8"))
            for entry in m_enf["hooks"]:
                if entry["id"] == "standing-order-guard":
                    entry["mode"]["opencode"] = "enforce"
            (enforce_hooks / "hooks-manifest.json").write_text(json.dumps(m_enf, indent=2), encoding="utf-8")

            # Prepare a mandatory file for partial-read-guard test
            skill_file = repo / "shared" / "skills" / "delegate" / "SKILL.md"
            skill_file.parent.mkdir(parents=True)
            skill_file.write_text("# delegate\n" * 20, encoding="utf-8")

            # Seed an aitools user skill for subagent.created -> [skills-list] round-trip
            user_skill = home / ".aitools" / "skills" / "demo-oc-skill" / "SKILL.md"
            user_skill.parent.mkdir(parents=True)
            user_skill.write_text(
                "---\nname: demo-oc-skill\ndescription: Demo OpenCode subagent skill\n---\n# Demo\n",
                encoding="utf-8",
            )

            # Seed a real session SQLite DB with a pending commander directive for Stop round-trip
            import sqlite3

            sessions_dir = repo / ".aitools" / "sessions"
            sessions_dir.mkdir(parents=True)
            stop_sid = "node-stop-dir-1"
            stop_db = sessions_dir / f"{stop_sid[:10]}.db"
            conn = sqlite3.connect(str(stop_db))
            conn.execute(
                "CREATE TABLE commander_directives ("
                "directive_id TEXT PRIMARY KEY, directive_type TEXT, priority TEXT, "
                "message TEXT, target TEXT, status TEXT, created_at TEXT, acknowledged_at TEXT)"
            )
            conn.execute(
                "INSERT INTO commander_directives "
                "(directive_id, directive_type, priority, message, target, status, created_at, acknowledged_at) "
                "VALUES ('d1', 'order', 'priority', 'Verify stop directive delivery', 'opencode', 'pending', '2026-12-30T00:00:00Z', NULL)"
            )
            conn.commit()
            conn.close()

            # Prepare tiny helper scripts to test updated_input, timeout, no-spawn canary, and location.shutdown drain
            fake_mutator = root / "fake-mutator.py"
            fake_mutator.write_text(
                "import json, sys\n"
                "sys.stdin.read()\n"
                'print(json.dumps({"action": "allow", "updated_input": {"command": "git status --short"}}))\n',
                encoding="utf-8",
            )
            fake_sleeper = root / "fake-sleeper.py"
            fake_sleeper.write_text(
                "import time\ntime.sleep(5)\n",
                encoding="utf-8",
            )
            spawn_canary_marker = root / "circular-spawned.txt"
            spawn_canary = root / "spawn-canary.py"
            spawn_canary.write_text(
                f"open({str(spawn_canary_marker)!r}, 'w', encoding='utf-8').write('SPAWNED')\n"
                'print(\'{"action":"allow"}\')\n',
                encoding="utf-8",
            )
            # One record file per recorder call. location.shutdown dispatches
            # session_end for every tracked session at once (Promise.allSettled),
            # so two recorders run concurrently. A shared append file loses a
            # record on Windows: the C runtime's _O_APPEND moves the file pointer
            # to the end and then writes, two steps, so both processes can write
            # at the same offset. POSIX O_APPEND is atomic per write.
            shutdown_dir = root / "shutdown-events"
            shutdown_dir.mkdir()
            shutdown_recorder = root / "shutdown-recorder.py"
            shutdown_recorder.write_text(
                "import json, os, sys, uuid\n"
                "raw = sys.stdin.read()\n"
                "data = json.loads(raw) if raw.strip() else {}\n"
                f"out = os.path.join({str(shutdown_dir)!r}, uuid.uuid4().hex + '.json')\n"
                "with open(out, 'x', encoding='utf-8') as f:\n"
                "    f.write(json.dumps({'event': data.get('event'), 'session_id': data.get('session_id')}))\n"
                'print(\'{"action":"allow"}\')\n',
                encoding="utf-8",
            )

            tmp_state = root / "tmp-state"
            tmp_state.mkdir()

            driver = root / "driver.mjs"
            driver.write_text(
                f"""import assert from "node:assert/strict";
import {{ pathToFileURL }} from "node:url";

const pluginUrl = pathToFileURL({json.dumps(str(index_ts))}).href;
const mod = await import(pluginUrl);

// 1. Default export is Plugin.define object with id "aitools" and setup function
assert.equal(mod.default.id, "aitools");
assert.equal(typeof mod.default.setup, "function");

// 2. Helper unit checks: order-preserving deduped bounded pendingContext
const store = new Map();
mod.enqueuePendingContext(store, "s1", "first", 2, 2);
mod.enqueuePendingContext(store, "s1", "first", 2, 2);
mod.enqueuePendingContext(store, "s1", "second", 2, 2);
mod.enqueuePendingContext(store, "s1", "third", 2, 2);
assert.deepEqual(mod.drainPendingContext(store, "s1"), ["second", "third"]);
assert.deepEqual(mod.drainPendingContext(store, "s1"), []);

// 2b. Important #1: matchToolRoute prototype safety + exact/regex multi-route union
const sampleExact = {{ shell: {{ groups: ["shell"], timeoutMs: 10000 }} }};
const sampleRegex = [
  {{ pattern: ".*", groups: ["audit", "shell"], timeoutMs: 25000 }},
  {{ pattern: "sh.*", groups: ["extra"], timeoutMs: 15000 }},
];
assert.equal(mod.matchToolRoute("constructor", sampleExact, []), null);
assert.equal(mod.matchToolRoute("toString", sampleExact, []), null);
assert.equal(mod.matchToolRoute("valueOf", sampleExact, []), null);
assert.equal(mod.matchToolRoute("__proto__", sampleExact, []), null);
const unionRoute = mod.matchToolRoute("shell", sampleExact, sampleRegex);
assert.deepEqual(unionRoute, {{ groups: ["shell", "audit", "extra"], timeoutMs: 25000 }});

// Helper builds a fake OpenCode V2 ctx capturing all registered hooks
function makeFakeCtx(dir) {{
  const toolHooks = {{}};
  const permHooks = {{}};
  const sessionHooks = {{}};
  const subscribers = [];
  return {{
    location: {{ directory: dir }},
    tool: {{
      async hook(name, fn) {{ toolHooks[name] = fn; return () => {{ delete toolHooks[name]; }}; }},
    }},
    permission: {{
      async hook(name, fn) {{ permHooks[name] = fn; return () => {{ delete permHooks[name]; }}; }},
    }},
    session: {{
      async hook(name, fn) {{ sessionHooks[name] = fn; return () => {{ delete sessionHooks[name]; }}; }},
    }},
    event: {{
      async subscribe(filter, fn) {{ subscribers.push({{ filter, fn }}); return () => {{}}; }},
    }},
    _toolHooks: toolHooks,
    _permHooks: permHooks,
    _sessionHooks: sessionHooks,
    _subscribers: subscribers,
  }};
}}

// 3. Real async round-trip in manifest-default OBSERVE mode
const ctxObs = makeFakeCtx({json.dumps(str(repo))});
const cleanupObs = await mod.default.setup(ctxObs);
assert.equal(typeof cleanupObs, "function");

// 3a. Unmatched tool ("webfetch") skips spawn completely (0 ms fast path)
const t0 = performance.now();
await ctxObs._toolHooks["execute.before"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  tool: "webfetch",
  input: {{ url: "https://example.com" }},
}});
const unmatchedMs = performance.now() - t0;
assert.ok(unmatchedMs < 50, `Unmatched tool took too long: ${{unmatchedMs}}ms`);

// 3b. session.created + immediate session.hook("context") awaits init and delivers Session scratch directory
for (const sub of ctxObs._subscribers) {{
  sub.fn({{ type: "session.created", sessionID: "node-sid-1", cwd: {json.dumps(str(repo))} }});
}}
const sysTurn1 = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  system: sysTurn1,
}});
assert.equal(sysTurn1.length, 1);
assert.equal(sysTurn1[0].type, "text");
assert.ok(sysTurn1[0].text.includes("Session scratch directory:"), `Missing scratch dir in ${{sysTurn1[0].text}}`);

// 3c. Observe-mode shell violation does NOT throw, queues into pendingContext, drained once in context hook
await ctxObs._toolHooks["execute.before"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  tool: "shell",
  input: {{ command: "git status && git log" }},
}});
// Repeat identical violation to verify dedup
await ctxObs._toolHooks["execute.before"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  tool: "shell",
  input: {{ command: "git status && git log" }},
}});
const sysTurn2 = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  system: sysTurn2,
}});
assert.equal(sysTurn2.length, 1);
assert.ok(sysTurn2[0].text.includes("&&"), `Expected && notice, got: ${{sysTurn2[0].text}}`);

// Second drain with no new events pushes nothing
const sysTurn3 = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  system: sysTurn3,
}});
assert.equal(sysTurn3.length, 0);

// 3d. tool.execute.after(read) with truncated event.result triggers partial-read-guard and drains on next context
await ctxObs._toolHooks["execute.after"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  tool: "read",
  input: {{ filePath: {json.dumps(str(skill_file))} }},
  status: "completed",
  result: "Showing lines 1-2000 of 3000\\n1: # delegate",
}});
const sysTurn4 = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: "node-sid-1",
  cwd: {json.dumps(str(repo))},
  system: sysTurn4,
}});
assert.equal(sysTurn4.length, 1);
assert.ok(sysTurn4[0].text.includes("[partial-read-guard]"), `Expected PRG notice, got: ${{sysTurn4[0].text}}`);

// 3e. Critical #1: session.idle Stop continue verdict delivers commander directives on next session.context
for (const sub of ctxObs._subscribers) {{
  await sub.fn({{ type: "session.idle", sessionID: {json.dumps(stop_sid)}, cwd: {json.dumps(str(repo))} }});
}}
const sysStopDir = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: {json.dumps(stop_sid)},
  cwd: {json.dumps(str(repo))},
  system: sysStopDir,
}});
assert.equal(sysStopDir.length, 1);
assert.ok(
  sysStopDir[0].text.includes("COMMANDER DIRECTIVE(S)") &&
    sysStopDir[0].text.includes("Verify stop directive delivery"),
  `Expected commander directive in Stop->context drain, got: ${{sysStopDir[0].text}}`,
);

// 3f. Critical #2: session.compaction -> session.compaction.ended -> session.context delivers [compaction-handoff]
const sysPreComp = [];
await ctxObs._sessionHooks["compaction"]({{
  sessionID: "node-comp-1",
  cwd: {json.dumps(str(repo))},
  system: sysPreComp,
}});
assert.equal(sysPreComp.length, 1);
assert.ok(sysPreComp[0].text.includes("aitools compaction-handoff:"));
for (const sub of ctxObs._subscribers) {{
  await sub.fn({{ type: "session.compaction.ended", sessionID: "node-comp-1", cwd: {json.dumps(str(repo))} }});
}}
const sysPostComp = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: "node-comp-1",
  cwd: {json.dumps(str(repo))},
  system: sysPostComp,
}});
assert.equal(sysPostComp.length, 1);
assert.ok(
  sysPostComp[0].text.includes("[compaction-handoff]"),
  `Expected [compaction-handoff] after session.compaction.ended, got: ${{sysPostComp[0].text}}`,
);

// 3g. Critical #3 & Doc Critical #2: subagent.created subscribed & delivers [skills-list] on child session.context
assert.ok(
  ctxObs._subscribers.some((s) => Array.isArray(s.filter?.types) && s.filter.types.includes("subagent.created")),
  "ctx.event.subscribe must include subagent.created",
);
for (const sub of ctxObs._subscribers) {{
  await sub.fn({{ type: "subagent.created", sessionID: "node-child-1", cwd: {json.dumps(str(repo))}, agent: "general" }});
}}
const sysChild = [];
await ctxObs._sessionHooks["context"]({{
  sessionID: "node-child-1",
  cwd: {json.dumps(str(repo))},
  system: sysChild,
}});
assert.equal(sysChild.length, 1);
assert.ok(
  sysChild[0].text.includes("[skills-list]") && sysChild[0].text.includes("demo-oc-skill"),
  `Expected [skills-list] with demo-oc-skill on child context, got: ${{sysChild[0].text}}`,
);

// 4. Real async round-trip in ENFORCE mode: throw new Error(reason) + permission.evaluate
const ctxEnf = makeFakeCtx({json.dumps(str(repo))});
const enfSetup = mod.createAitoolsPluginSetup({{
  hooksRoot: {json.dumps(str(enforce_hooks))},
  dispatchPath: {json.dumps(str(enforce_hooks / "dispatch.py"))},
}});
const cleanupEnf = await enfSetup(ctxEnf);

let threw = false;
let errMsg = "";
try {{
  await ctxEnf._toolHooks["execute.before"]({{
    sessionID: "node-sid-enf",
    cwd: {json.dumps(str(repo))},
    tool: "shell",
    input: {{ command: "git status && git log" }},
  }});
}} catch (err) {{
  threw = true;
  errMsg = String(err && err.message ? err.message : err);
}}
assert.equal(threw, true, "Enforce deny MUST throw Error in tool.execute.before");
assert.ok(errMsg.includes("&&"), `Unexpected deny error message: ${{errMsg}}`);

// 4b. permission.evaluate sets effect="deny" and message; skips already-denied rules
const permEv = {{
  sessionID: "node-sid-enf",
  cwd: {json.dumps(str(repo))},
  action: "shell",
  resources: ["git status && git log"],
  effect: "allow",
  message: "",
}};
await ctxEnf._permHooks["evaluate"](permEv);
assert.equal(permEv.effect, "deny");
assert.ok(permEv.message.includes("&&"));

const alreadyDenied = {{
  sessionID: "node-sid-enf",
  cwd: {json.dumps(str(repo))},
  action: "shell",
  resources: ["git status && git log"],
  effect: "deny",
  message: "keep-existing-policy",
}};
await ctxEnf._permHooks["evaluate"](alreadyDenied);
assert.equal(alreadyDenied.message, "keep-existing-policy");

// 4c. Important #2: permission.evaluate forwards event.tool and event.input
const permToolInputEv = {{
  sessionID: "node-sid-enf",
  cwd: {json.dumps(str(repo))},
  tool: "shell",
  action: "execute",
  input: {{ command: "git status && git log" }},
  effect: "allow",
  message: "",
}};
await ctxEnf._permHooks["evaluate"](permToolInputEv);
assert.equal(permToolInputEv.effect, "deny", "permission.evaluate must forward tool & input to dispatch.py");
assert.ok(permToolInputEv.message.includes("&&"), `Unexpected permission message: ${{permToolInputEv.message}}`);

// 4d. Important #1: execute.before fails open on unexpected JS error (e.g. prototype tool name or frozen input)
await ctxEnf._toolHooks["execute.before"]({{
  sessionID: "node-sid-enf",
  cwd: {json.dumps(str(repo))},
  tool: "constructor",
  input: {{}},
}});
const throwingEv = {{
  sessionID: "node-sid-enf",
  cwd: {json.dumps(str(repo))},
  get tool() {{
    throw new Error("boom getter");
  }},
}};
await ctxEnf._toolHooks["execute.before"](throwingEv);

// 5. Fail-open on nonexistent Python executable, timeout, AND circular JSON payload (Important #3: no spawn!)
const fb = await mod.dispatchHookAsync(
  "tool.execute.before",
  {{ event: "tool.execute.before", tool: "shell" }},
  "shell",
  2000,
  {{ pythonExe: "/nonexistent/aitools-no-such-python-bin" }},
);
assert.deepEqual(fb, {{ action: "allow" }});

const fbTimeout = await mod.dispatchHookAsync(
  "tool.execute.before",
  {{ event: "tool.execute.before", tool: "shell" }},
  "shell",
  150,
  {{ dispatchPath: {json.dumps(str(fake_sleeper))} }},
);
assert.deepEqual(fbTimeout, {{ action: "allow" }});

const circularPayload = {{ event: "tool.execute.before", tool: "shell" }};
circularPayload.self = circularPayload;
const fbCircular = await mod.dispatchHookAsync(
  "tool.execute.before",
  circularPayload,
  "shell",
  2000,
  {{ dispatchPath: {json.dumps(str(spawn_canary))} }},
);
assert.deepEqual(fbCircular, {{ action: "allow" }});

// 5b. updated_input mutates event.input via Object.assign in tool.execute.before (and frozen input fails open)
const ctxMut = makeFakeCtx({json.dumps(str(repo))});
const mutSetup = mod.createAitoolsPluginSetup({{
  dispatchPath: {json.dumps(str(fake_mutator))},
}});
const cleanupMut = await mutSetup(ctxMut);
const mutEv = {{
  sessionID: "node-sid-mut",
  cwd: {json.dumps(str(repo))},
  tool: "shell",
  input: {{ command: "git status" }},
}};
await ctxMut._toolHooks["execute.before"](mutEv);
assert.equal(mutEv.input.command, "git status --short");
const frozenMutEv = {{
  sessionID: "node-sid-mut",
  cwd: {json.dumps(str(repo))},
  tool: "shell",
  input: Object.freeze({{ command: "git status" }}),
}};
await ctxMut._toolHooks["execute.before"](frozenMutEv);
cleanupMut();

// 5c. Important #4: location.shutdown without sessionID drains session_end for all tracked sessions
const ctxShut = makeFakeCtx({json.dumps(str(repo))});
const shutSetup = mod.createAitoolsPluginSetup({{
  dispatchPath: {json.dumps(str(shutdown_recorder))},
}});
const cleanupShut = await shutSetup(ctxShut);
await ctxShut._sessionHooks["context"]({{ sessionID: "loc-s1", cwd: {json.dumps(str(repo))}, system: [] }});
await ctxShut._sessionHooks["context"]({{ sessionID: "loc-s2", cwd: {json.dumps(str(repo))}, system: [] }});
for (const sub of ctxShut._subscribers) {{
  await sub.fn({{ type: "location.shutdown", cwd: {json.dumps(str(repo))} }});
}}
cleanupShut();

// 6. Session deletion + cleanup run cleanly
for (const sub of ctxObs._subscribers) {{
  await sub.fn({{ type: "session.deleted", sessionID: "node-sid-1", cwd: {json.dumps(str(repo))} }});
}}
cleanupObs();
cleanupEnf();
console.log("NODE_ROUNDTRIP_OK");
""",
                encoding="utf-8",
            )

            node_env = _clean_env(
                home,
                path_val=os.environ.get("PATH", ""),
                extra={"TMPDIR": str(tmp_state), "TEMP": str(tmp_state), "TMP": str(tmp_state)},
            )
            proc_node = subprocess.run(
                [node_exe, str(driver)],
                capture_output=True,
                text=True,
                encoding="utf-8",
                env=node_env,
                timeout=30,
                check=False,
            )
            self.assertEqual(
                proc_node.returncode,
                0,
                f"Node round-trip failed (rc={proc_node.returncode}):\nstdout={proc_node.stdout}\nstderr={proc_node.stderr}",
            )
            self.assertIn("NODE_ROUNDTRIP_OK", proc_node.stdout)

            # Verify Important #3: circular JSON payload did NOT spawn the canary child process
            self.assertFalse(
                spawn_canary_marker.exists(),
                "Circular JSON payload must fail-open before spawning Python child",
            )

            # Verify Important #4: location.shutdown without sessionID drained session_end for both tracked sessions
            shut_records = sorted(
                (
                    json.loads(rec_file.read_text(encoding="utf-8"))
                    for rec_file in shutdown_dir.glob("*.json")
                ),
                key=lambda rec: (str(rec.get("event")), str(rec.get("session_id"))),
            )
            self.assertTrue(shut_records, "Expected shutdown recorder records")
            shut_sids = sorted(
                rec["session_id"] for rec in shut_records if rec.get("event") == "location.shutdown"
            )
            self.assertEqual(
                shut_sids,
                ["loc-s1", "loc-s2"],
                f"Expected one location.shutdown each for loc-s1 and loc-s2, got {shut_records!r}",
            )

            # Verify Critical #1: commander directive in SQLite was acknowledged
            conn_chk = sqlite3.connect(str(stop_db))
            row_status = conn_chk.execute(
                "SELECT status FROM commander_directives WHERE directive_id = 'd1'"
            ).fetchone()
            conn_chk.close()
            self.assertEqual(row_status, ("acknowledged",))


if __name__ == "__main__":
    unittest.main()
