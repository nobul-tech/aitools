#!/usr/bin/env python3
"""test-register-hooks.py -- unit and integration tests for scripts/register-hooks.py
and shared/hooks/hooks-manifest.json (v2.0).

Intent:
    Purpose: Verify cross-platform multi-harness hook registration, manifest v2.0
    schema and rollout invariants, Antigravity single-target safety (RFI 1d6c-19 /
    Review Focus #3), absolute non-shim Python validation and empty-PATH command
    execution (Review Focus #2), Claude Code PostToolUse Write|Edit gating
    (Review Focus #6), read-then-merge with backups and idempotent verification,
    legacy ~/.claude/hooks/ migration, --dry-run, and corrupt JSON handling.
    Scope: Tests for scripts/register-hooks.py, shared/hooks/hooks-manifest.json,
    scripts/check-hook-parity.py, and scripts/setup-user-hooks.{sh,ps1} wrappers.
    Audience: Wave 3 Task 12 & Task 13 implementers, CI across macOS/Linux/Windows, and reviewers.

Usage:
    python3 tests/hooks/test-register-hooks.py -v   (python on Windows)

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import importlib.util
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = REPO_ROOT / "scripts" / "register-hooks.py"
MANIFEST_PATH = REPO_ROOT / "shared" / "hooks" / "hooks-manifest.json"
SHARED_HOOKS_DIR = REPO_ROOT / "shared" / "hooks"


def _load_register_module() -> Any:
    """Import scripts/register-hooks.py as a module (fails cleanly if absent)."""
    if not SCRIPT_PATH.is_file():
        raise FileNotFoundError(f"Missing registration engine: {SCRIPT_PATH}")
    spec = importlib.util.spec_from_file_location("register_hooks_mod", SCRIPT_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Cannot load module spec from {SCRIPT_PATH}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _stage_hooks_root(dest_hooks: Path) -> None:
    """Copy real shared/hooks runtime + manifest v2 + legacy script into isolated TEST_HOME."""
    dest_hooks.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SHARED_HOOKS_DIR / "dispatch.py", dest_hooks / "dispatch.py")
    shutil.copy2(MANIFEST_PATH, dest_hooks / "hooks-manifest.json")
    shutil.copytree(SHARED_HOOKS_DIR / "ait_hooks", dest_hooks / "ait_hooks")
    legacy_src = SHARED_HOOKS_DIR / "legacy"
    if legacy_src.is_dir():
        shutil.copytree(legacy_src, dest_hooks / "legacy")


def _clean_env(test_home: Path, *, path_val: str = "", extra: dict[str, str] | None = None) -> dict[str, str]:
    """Construct an isolated environment pointing HOME/USERPROFILE at test_home."""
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
    """Execute scripts/register-hooks.py in a subprocess under isolated TEST_HOME."""
    if not SCRIPT_PATH.is_file():
        raise FileNotFoundError(f"Missing registration engine: {SCRIPT_PATH}")
    cmd = [sys.executable, str(SCRIPT_PATH), *args]
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        env=_clean_env(test_home, path_val=path_val, extra=extra_env),
        timeout=30,
        check=False,
    )


class TestManifestV2Schema(unittest.TestCase):
    """Validate shared/hooks/hooks-manifest.json v2.0 schema and rollout invariants."""

    def setUp(self) -> None:
        self.manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))

    def test_schema_version_and_top_level_keys(self) -> None:
        self.assertEqual(self.manifest.get("meta", {}).get("schemaVersion"), "2.0")
        for key in ("meta", "harnesses", "capabilities", "hooks", "retired", "migrated_legacy"):
            self.assertIn(key, self.manifest, f"Manifest v2 missing top-level key {key!r}")

    def test_harnesses_metadata_complete(self) -> None:
        harnesses = self.manifest["harnesses"]
        for hid in ("claude-code", "antigravity", "cursor", "opencode", "grok-tui", "codex", "gemini-cli"):
            self.assertIn(hid, harnesses, f"Missing harness metadata for {hid}")
            h = harnesses[hid]
            self.assertIn(h.get("tier"), (1, 2))
            self.assertIn("posix", h.get("configPath", {}))
            self.assertIn("windows", h.get("configPath", {}))
            self.assertIn("detectPath", h)
            self.assertIn(h.get("timeoutUnit"), ("seconds", "milliseconds"))
            self.assertIsInstance(h.get("supportsSessionEnd"), bool)

    def test_all_17_python_modules_and_legacy_workflow_registered(self) -> None:
        hooks = self.manifest["hooks"]
        registered_modules = {
            h["module"] for h in hooks if isinstance(h, dict) and isinstance(h.get("module"), str)
        }
        expected_modules = {
            f"ait_hooks.hooks.{p.stem}"
            for p in (SHARED_HOOKS_DIR / "ait_hooks" / "hooks").glob("*.py")
            if p.name != "__init__.py"
        }
        self.assertEqual(len(expected_modules), 17)
        self.assertEqual(registered_modules, expected_modules)
        self.assertIn("ait_hooks.hooks.partial_read_guard", registered_modules)

        subprocess_entries = [h for h in hooks if h.get("runner") == "subprocess"]
        self.assertEqual(len(subprocess_entries), 1)
        wf = subprocess_entries[0]
        self.assertEqual(wf.get("script"), "legacy/workflow-delegation-guard.sh")
        self.assertTrue((SHARED_HOOKS_DIR / "legacy" / "workflow-delegation-guard.sh").is_file())
        self.assertEqual(wf.get("matcher", {}).get("claude-code"), "Workflow|Execute")

    def test_pre_tool_use_rollout_modes_and_child_scoped_invariants(self) -> None:
        hooks = self.manifest["hooks"]
        pre_tool_count = 0
        for entry in hooks:
            events = entry.get("event")
            ev_list = [events] if isinstance(events, str) else list(events or [])
            if "pre_tool_use" in ev_list:
                pre_tool_count += 1
                # subagent-skills-list MUST NEVER fire on pre_tool_use (Review Focus #6)
                self.assertNotIn("subagent_skills_list", str(entry.get("module", "")))
                mode = entry.get("mode", {})
                self.assertIsInstance(mode, dict, f"PreToolUse hook {entry.get('id')} needs mode map")
                # Every newly onboarded harness starts at observe (hook-rollout.md)
                for h_new in ("antigravity", "cursor", "opencode", "grok-tui", "codex", "gemini-cli"):
                    if h_new in entry.get("harnesses", []):
                        self.assertEqual(
                            mode.get(h_new),
                            "observe",
                            f"{entry.get('id')} must be observe on {h_new}",
                        )
            # Claude Code enforcement modes preserved
            if entry.get("id") == "standing-order-guard":
                self.assertEqual(entry["mode"]["claude-code"], "enforce")
            elif entry.get("id") == "blocked-subagent-guard":
                self.assertEqual(entry["mode"]["claude-code"], "enforce")
            elif entry.get("id") == "delegation-duty-guard":
                self.assertEqual(entry["mode"]["claude-code"], "observe")
        self.assertGreaterEqual(pre_tool_count, 5)

    def test_retired_and_migrated_legacy_lists(self) -> None:
        retired = set(self.manifest["retired"])
        for name in (
            "failure-mode-identity-stop.sh",
            "failure-mode-verify-stop.sh",
            "surfacing-duty-stop.sh",
            "estimate-refresh-stop.sh",
            "intent-sentinel-stop.sh",
        ):
            self.assertIn(name, retired)

        migrated = set(self.manifest["migrated_legacy"])
        for name in (
            "standing-order-guard.sh",
            "delegation-duty-guard.sh",
            "workflow-delegation-guard.sh",
            "intelligence-stop.py",
            "ait-harvest.py",
            "compaction-handoff.sh",
            "subagent-skills-list.sh",
        ):
            self.assertIn(name, migrated)


class TestRegisterHooks(unittest.TestCase):
    """End-to-end and unit tests for scripts/register-hooks.py under isolated TEST_HOME."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-reg-")
        self.root = Path(self._tmp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir(parents=True)
        self.hooks_root = self.home / ".aitools" / "hooks"
        _stage_hooks_root(self.hooks_root)
        self.python_exe = os.path.abspath(sys.executable)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_fresh_install_registers_all_detected_tier1_harnesses(self) -> None:
        (self.home / ".gemini" / "config").mkdir(parents=True)
        (self.home / ".cursor").mkdir(parents=True)

        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        summary = json.loads(proc.stdout)

        for hid in ("claude-code", "antigravity", "cursor"):
            self.assertIn(hid, summary["added"])
            self.assertEqual(summary["harnesses"][hid]["status"], "added")
        self.assertEqual(summary["errors"], [])

        cc_path = self.home / ".claude" / "settings.json"
        agy_path = self.home / ".gemini" / "config" / "hooks.json"
        cur_path = self.home / ".cursor" / "hooks.json"
        deployed_path = self.hooks_root / ".deployed-harnesses.json"

        self.assertTrue(cc_path.is_file())
        self.assertTrue(agy_path.is_file())
        self.assertTrue(cur_path.is_file())
        self.assertTrue(deployed_path.is_file())

        deployed = json.loads(deployed_path.read_text(encoding="utf-8"))
        self.assertEqual(set(deployed["harnesses"]), {"claude-code", "antigravity", "cursor"})
        self.assertRegex(deployed["updated"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")

        # Verify Antigravity PreInvocation is registered to drain pending context
        # and aitools-file_read registers partial-read-guard on PostToolUse(read_file)
        agy_cfg = json.loads(agy_path.read_text(encoding="utf-8"))
        self.assertIn("aitools-pre_model", agy_cfg)
        self.assertIn("PreInvocation", agy_cfg["aitools-pre_model"])
        self.assertIn("aitools-file_read", agy_cfg)
        self.assertEqual(agy_cfg["aitools-file_read"]["PostToolUse"][0]["matcher"], "read_file")

        # Verify Cursor postToolUse includes blanket drain entry, Write fixup, and Read partial-read-guard
        cur_cfg = json.loads(cur_path.read_text(encoding="utf-8"))
        self.assertEqual(cur_cfg["version"], 1)
        self.assertIn("postToolUse", cur_cfg["hooks"])
        post_handlers = cur_cfg["hooks"]["postToolUse"]
        self.assertTrue(any("matcher" not in h for h in post_handlers))
        self.assertTrue(any(h.get("matcher") == "Write" for h in post_handlers))
        self.assertTrue(any(h.get("matcher") == "Read" for h in post_handlers))

        # Verify Claude Code PostToolUse NEVER includes Read (Review Focus #6 preserved!)
        cc_cfg = json.loads(cc_path.read_text(encoding="utf-8"))
        cc_post_matchers = [g["matcher"] for g in cc_cfg["hooks"]["PostToolUse"]]
        self.assertEqual(cc_post_matchers, ["Write|Edit"])

    def test_register_antigravity_single_target_never_touches_config_or_mcp(self) -> None:
        """Review Focus #3 / RFI 1d6c-19: write ONLY ~/.gemini/config/hooks.json."""
        gemini_cfg = self.home / ".gemini" / "config"
        gemini_cfg.mkdir(parents=True)
        cfg_file = gemini_cfg / "config.json"
        mcp_file = gemini_cfg / "mcp_config.json"
        cfg_bytes = b'{\n  "plugins": {"aitools": {"enabled": true}},\n  "custom": 42\n}\n'
        mcp_bytes = b'{\n  "mcpServers": {"demo": {"command": "echo"}}\n}\n'
        cfg_file.write_bytes(cfg_bytes)
        mcp_file.write_bytes(mcp_bytes)

        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")

        self.assertTrue((gemini_cfg / "hooks.json").is_file())
        self.assertFalse((gemini_cfg / "plugins" / "aitools" / "hooks.json").exists())
        self.assertEqual(cfg_file.read_bytes(), cfg_bytes)
        self.assertEqual(mcp_file.read_bytes(), mcp_bytes)

        # Second sub-case: when ~/.gemini/config is absent (and no agy on PATH),
        # ~/.gemini/config MUST NOT be created.
        home2 = self.root / "home_no_agy"
        home2.mkdir(parents=True)
        hooks2 = home2 / ".aitools" / "hooks"
        _stage_hooks_root(hooks2)

        proc2 = _run_register(
            ["--hooks-root", str(hooks2), "--python", self.python_exe],
            home2,
            path_val="",
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        summary2 = json.loads(proc2.stdout)
        self.assertNotIn("antigravity", summary2["harnesses"])
        self.assertFalse((home2 / ".gemini" / "config").exists())

    def test_registered_command_runs_under_empty_path(self) -> None:
        """Review Focus #2 / Superpowers hardening: reject shims, embed abs paths, run under PATH=''."""
        mod = _load_register_module()

        # Reject Windows Store / System32 / Sysnative shims (case-insensitive, / and \)
        for bad_py in (
            r"C:\Users\jose\AppData\Local\Microsoft\WindowsApps\python.exe",
            r"C:/Users/jose/AppData/Local/Microsoft/windowsapps/python3.exe",
            r"C:\Windows\System32\python.exe",
            r"C:/WINDOWS/system32/python3.exe",
            r"C:\Windows\Sysnative\python.exe",
            r"c:/windows/sysnative/python.exe",
            "python3",
            "./python3",
            str(self.root / "does-not-exist-python"),
        ):
            resolved, err = mod.validate_python_executable(bad_py)
            self.assertIsNone(resolved, f"Should reject {bad_py!r}")
            self.assertIsNotNone(err, f"Missing error message for {bad_py!r}")

        # CLI must also exit 1 when given a shim path
        proc_bad = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                r"C:\Users\jose\AppData\Local\Microsoft\WindowsApps\python.exe",
            ],
            self.home,
        )
        self.assertEqual(proc_bad.returncode, 1)

        # Reject Python < 3.10 via mock executable on POSIX (or unit helper)
        if os.name != "nt":
            old_py = self.root / "fake-py39"
            old_py.write_text("#!/bin/sh\necho 3.9\n", encoding="utf-8")
            old_py.chmod(0o755)
            resolved_old, err_old = mod.validate_python_executable(str(old_py))
            self.assertIsNone(resolved_old)
            self.assertIn("3.10", str(err_old))

        # Now register with real absolute Python and execute the registered command under empty PATH
        (self.home / ".gemini" / "config").mkdir(parents=True)
        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")

        cc_cfg = json.loads((self.home / ".claude" / "settings.json").read_text(encoding="utf-8"))
        shell_groups = [
            g for g in cc_cfg["hooks"]["PreToolUse"] if "Bash" in g.get("matcher", "")
        ]
        self.assertEqual(len(shell_groups), 1)
        cc_cmd = shell_groups[0]["hooks"][0]["command"]
        self.assertIn(self.python_exe.replace("\\", "/"), cc_cmd)
        self.assertIn(str((self.hooks_root / "dispatch.py").resolve()).replace("\\", "/"), cc_cmd)

        # Execute the registered Claude Code command directly under empty PATH
        empty_env = _clean_env(self.home, path_val="")
        payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": "git status"}})
        if os.name == "nt":
            argv = shlex.split(cc_cmd, posix=True)
            run_proc = subprocess.run(
                argv,
                input=payload,
                capture_output=True,
                text=True,
                env=empty_env,
                timeout=20,
                check=False,
            )
        else:
            run_proc = subprocess.run(
                ["/bin/sh", "-c", cc_cmd],
                input=payload,
                capture_output=True,
                text=True,
                env=empty_env,
                timeout=20,
                check=False,
            )
        self.assertEqual(run_proc.returncode, 0, f"cmd={cc_cmd}\nstderr={run_proc.stderr}")

        # Also verify Antigravity registered command executes cleanly under empty PATH
        agy_cfg = json.loads(
            (self.home / ".gemini" / "config" / "hooks.json").read_text(encoding="utf-8")
        )
        agy_cmd = agy_cfg["aitools-shell"]["PreToolUse"][0]["hooks"][0]["command"]
        agy_payload = json.dumps(
            {"toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}}}
        )
        if os.name == "nt":
            # Pass raw string to CreateProcessW so list2cmdline does not escape
            # inner quotes into `\"` (which cmd.exe /c treats literally).
            comspec = empty_env.get("COMSPEC", "cmd.exe")
            agy_run = subprocess.run(
                f'"{comspec}" /c {agy_cmd}',
                input=agy_payload,
                capture_output=True,
                text=True,
                env=empty_env,
                timeout=20,
                check=False,
            )
        else:
            agy_run = subprocess.run(
                ["/bin/sh", "-c", agy_cmd],
                input=agy_payload,
                capture_output=True,
                text=True,
                env=empty_env,
                timeout=20,
                check=False,
            )
        self.assertEqual(agy_run.returncode, 0, f"cmd={agy_cmd}\nstderr={agy_run.stderr}")
        self.assertEqual(json.loads(agy_run.stdout), {"decision": "allow"})

    def test_claude_post_tool_use_matcher_gated_to_write_edit(self) -> None:
        """Review Focus #6: Claude Code PostToolUse strictly Write|Edit only; all 8 events intact."""
        proc = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code",
            ],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")

        cc_cfg = json.loads((self.home / ".claude" / "settings.json").read_text(encoding="utf-8"))
        hooks = cc_cfg["hooks"]

        # PostToolUse ONLY on Write|Edit (no blanket matcher "")
        self.assertIn("PostToolUse", hooks)
        post_matchers = [g["matcher"] for g in hooks["PostToolUse"]]
        self.assertEqual(post_matchers, ["Write|Edit"])
        self.assertNotIn("", post_matchers)

        # Required events present
        for ev in (
            "SessionStart",
            "SessionEnd",
            "SubagentStart",
            "PreCompact",
            "PostCompact",
            "PreToolUse",
            "PostToolUse",
            "Stop",
        ):
            self.assertIn(ev, hooks, f"Missing Claude Code event {ev}")

        # SessionStart has both "" and "compact"
        ss_matchers = [g["matcher"] for g in hooks["SessionStart"]]
        self.assertIn("", ss_matchers)
        self.assertIn("compact", ss_matchers)

        # Workflow|Execute preserved on PreToolUse
        pre_matchers = [g["matcher"] for g in hooks["PreToolUse"]]
        self.assertIn("Workflow|Execute", pre_matchers)

        # subagent_skills_list is NEVER on PreToolUse
        pre_cmds = [h["command"] for g in hooks["PreToolUse"] for h in g["hooks"]]
        for cmd in pre_cmds:
            self.assertNotIn("subagent_skills", cmd)
            self.assertNotIn("subagent-skills", cmd)

    def test_read_then_merge_preserves_user_hooks_creates_backup_and_idempotent(self) -> None:
        # Seed pre-existing configs with user hooks, non-hook keys, and legacy aitools hooks
        (self.home / ".claude").mkdir(parents=True)
        (self.home / ".gemini" / "config").mkdir(parents=True)
        (self.home / ".cursor").mkdir(parents=True)

        cc_path = self.home / ".claude" / "settings.json"
        cc_path.write_text(
            json.dumps(
                {
                    "permissions": {"deny": ["Bash(rm -rf /)"]},
                    "customKey": "keep-me",
                    "hooks": {
                        "PreToolUse": [
                            {
                                "matcher": "Bash",
                                "hooks": [
                                    {
                                        "type": "command",
                                        "command": 'bash "/Users/me/.claude/hooks/standing-order-guard.sh"',
                                    },
                                    {
                                        "type": "command",
                                        "command": 'bash "/Users/me/.claude/hooks/my-user-guard.sh"',
                                    },
                                ],
                            }
                        ],
                        "Stop": [
                            {
                                "matcher": "",
                                "hooks": [
                                    {
                                        "type": "command",
                                        "command": 'bash "/Users/me/.claude/hooks/failure-mode-identity-stop.sh"',
                                    }
                                ],
                            }
                        ],
                    },
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

        agy_path = self.home / ".gemini" / "config" / "hooks.json"
        agy_path.write_text(
            json.dumps(
                {
                    "my-user-agy-hook": {
                        "enabled": True,
                        "SessionStart": [{"type": "command", "command": "echo hi"}],
                    },
                    "aitools-stale-group": {
                        "enabled": True,
                        "Stop": [{"type": "command", "command": "echo stale"}],
                    },
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

        cur_path = self.home / ".cursor" / "hooks.json"
        cur_path.write_text(
            json.dumps(
                {
                    "version": 1,
                    "customCursor": True,
                    "hooks": {
                        "preToolUse": [
                            {"matcher": "Shell", "command": "echo my-cursor-user-hook"},
                            {
                                "matcher": "Shell",
                                "command": 'python3 "/old/.aitools/hooks/dispatch.py" --harness cursor --event preToolUse',
                            },
                        ]
                    },
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

        # First merge run -> updates all 3, creates backups, preserves user hooks & non-hook keys
        proc1 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc1.returncode, 0, f"stderr={proc1.stderr}\nstdout={proc1.stdout}")
        sum1 = json.loads(proc1.stdout)
        self.assertEqual(set(sum1["updated"]), {"claude-code", "antigravity", "cursor"})

        # Verify backups exist
        self.assertEqual(len(list(cc_path.parent.glob("settings.json.bak.*"))), 1)
        self.assertEqual(len(list(agy_path.parent.glob("hooks.json.bak.*"))), 1)
        self.assertEqual(len(list(cur_path.parent.glob("hooks.json.bak.*"))), 1)

        # Verify Claude merge: user hook + non-hook keys preserved; legacy hooks replaced
        cc_after = json.loads(cc_path.read_text(encoding="utf-8"))
        self.assertEqual(cc_after["permissions"], {"deny": ["Bash(rm -rf /)"]})
        self.assertEqual(cc_after["customKey"], "keep-me")
        cc_cmds = [h["command"] for g in cc_after["hooks"]["PreToolUse"] for h in g["hooks"]]
        self.assertIn('bash "/Users/me/.claude/hooks/my-user-guard.sh"', cc_cmds)
        self.assertFalse(any("standing-order-guard.sh" in c for c in cc_cmds))
        stop_cmds = [h["command"] for g in cc_after["hooks"]["Stop"] for h in g["hooks"]]
        self.assertFalse(any("failure-mode-identity-stop.sh" in c for c in stop_cmds))

        # Verify Antigravity merge: user entry preserved, stale aitools-* removed
        agy_after = json.loads(agy_path.read_text(encoding="utf-8"))
        self.assertIn("my-user-agy-hook", agy_after)
        self.assertNotIn("aitools-stale-group", agy_after)
        self.assertIn("aitools-shell", agy_after)

        # Verify Cursor merge: user hook + extra key preserved, old dispatch replaced
        cur_after = json.loads(cur_path.read_text(encoding="utf-8"))
        self.assertTrue(cur_after["customCursor"])
        cur_pre_cmds = [h["command"] for h in cur_after["hooks"]["preToolUse"]]
        self.assertIn("echo my-cursor-user-hook", cur_pre_cmds)
        self.assertFalse(any("/old/.aitools/hooks/dispatch.py" in c for c in cur_pre_cmds))

        # Second run -> idempotent verified, NO new backups created
        proc2 = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        sum2 = json.loads(proc2.stdout)
        self.assertEqual(set(sum2["verified"]), {"claude-code", "antigravity", "cursor"})
        self.assertEqual(sum2["updated"], [])
        self.assertEqual(sum2["added"], [])
        self.assertEqual(len(list(cc_path.parent.glob("settings.json.bak.*"))), 1)
        self.assertEqual(len(list(agy_path.parent.glob("hooks.json.bak.*"))), 1)
        self.assertEqual(len(list(cur_path.parent.glob("hooks.json.bak.*"))), 1)

    def test_backup_pruning_keeps_at_most_20(self) -> None:
        (self.home / ".claude").mkdir(parents=True)
        cc_path = self.home / ".claude" / "settings.json"
        cc_path.write_text('{"custom": 1}\n', encoding="utf-8")
        # Seed 22 old backups
        for i in range(1, 23):
            bak = self.home / ".claude" / f"settings.json.bak.2026-01-{i:02d}T000000Z"
            bak.write_text("{}", encoding="utf-8")

        proc = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code",
            ],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        baks = sorted(p.name for p in (self.home / ".claude").glob("settings.json.bak.*"))
        self.assertEqual(len(baks), 20)
        self.assertNotIn("settings.json.bak.2026-01-01T000000Z", baks)
        self.assertNotIn("settings.json.bak.2026-01-02T000000Z", baks)

    def test_legacy_claude_hooks_migration_removes_managed_preserves_custom(self) -> None:
        legacy_dir = self.home / ".claude" / "hooks"
        legacy_dir.mkdir(parents=True)
        (legacy_dir / "standing-order-guard.sh").write_text("#!/bin/sh\n", encoding="utf-8")
        (legacy_dir / "failure-mode-identity-stop.sh").write_text("#!/bin/sh\n", encoding="utf-8")
        (legacy_dir / "intelligence-stop.py").write_text("# old\n", encoding="utf-8")
        custom_path = legacy_dir / "my-custom-hook.sh"
        custom_path.write_text("#!/bin/sh\necho custom\n", encoding="utf-8")

        proc = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code",
            ],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        summary = json.loads(proc.stdout)

        # Managed legacy/retired files removed and backed up
        for fname in (
            "standing-order-guard.sh",
            "failure-mode-identity-stop.sh",
            "intelligence-stop.py",
        ):
            self.assertFalse((legacy_dir / fname).exists(), f"{fname} should be removed")
            self.assertEqual(
                len(list(legacy_dir.glob(f"{fname}.bak.*"))),
                1,
                f"{fname} must be backed up before removal",
            )
            self.assertIn(fname, summary["removed"])

        # Unmanaged user hook untouched
        self.assertTrue(custom_path.is_file())
        self.assertEqual(custom_path.read_text(encoding="utf-8"), "#!/bin/sh\necho custom\n")
        self.assertIn("my-custom-hook.sh", summary["preserved"])

    def test_dry_run_writes_zero_files_and_outputs_planned_changes(self) -> None:
        (self.home / ".gemini" / "config").mkdir(parents=True)
        (self.home / ".cursor").mkdir(parents=True)
        legacy_dir = self.home / ".claude" / "hooks"
        legacy_dir.mkdir(parents=True)
        (legacy_dir / "standing-order-guard.sh").write_text("#!/bin/sh\n", encoding="utf-8")

        proc = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--dry-run",
            ],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        summary = json.loads(proc.stdout)
        self.assertTrue(summary["dry_run"])
        self.assertEqual(set(summary["added"]), {"claude-code", "antigravity", "cursor"})
        self.assertIn("standing-order-guard.sh", summary["removed"])
        self.assertTrue(summary["actions"])

        # Zero files written or removed
        self.assertFalse((self.home / ".claude" / "settings.json").exists())
        self.assertFalse((self.home / ".gemini" / "config" / "hooks.json").exists())
        self.assertFalse((self.home / ".cursor" / "hooks.json").exists())
        self.assertFalse((self.hooks_root / ".deployed-harnesses.json").exists())
        self.assertTrue((legacy_dir / "standing-order-guard.sh").is_file())

    def test_corrupt_json_refuses_without_force_and_overwrites_with_force(self) -> None:
        (self.home / ".claude").mkdir(parents=True)
        cc_path = self.home / ".claude" / "settings.json"
        corrupt_text = "{ this is not valid JSON"
        cc_path.write_text(corrupt_text, encoding="utf-8")

        # Without --force: must refuse overwrite, emit error, exit 1, keep original bytes
        proc1 = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code",
            ],
            self.home,
        )
        self.assertEqual(proc1.returncode, 1)
        sum1 = json.loads(proc1.stdout)
        self.assertTrue(sum1["errors"])
        self.assertEqual(sum1["harnesses"]["claude-code"]["status"], "error")
        self.assertEqual(cc_path.read_text(encoding="utf-8"), corrupt_text)

        # With --force: backs up corrupt file, emits warning, writes valid merged config, exits 0
        proc2 = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code",
                "--force",
            ],
            self.home,
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        sum2 = json.loads(proc2.stdout)
        self.assertEqual(sum2["errors"], [])
        self.assertTrue(sum2["warnings"])
        self.assertEqual(sum2["harnesses"]["claude-code"]["status"], "updated")

        baks = list((self.home / ".claude").glob("settings.json.bak.*"))
        self.assertEqual(len(baks), 1)
        self.assertEqual(baks[0].read_text(encoding="utf-8"), corrupt_text)

        repaired = json.loads(cc_path.read_text(encoding="utf-8"))
        self.assertIn("hooks", repaired)
        self.assertIn("PreToolUse", repaired["hooks"])

    def test_summary_file_written_when_requested(self) -> None:
        summary_file = self.root / "summary.json"
        proc = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code",
                "--summary-file",
                str(summary_file),
            ],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        self.assertTrue(summary_file.is_file())
        from_stdout = json.loads(proc.stdout)
        from_file = json.loads(summary_file.read_text(encoding="utf-8"))
        self.assertEqual(from_stdout, from_file)

    def test_help_flag_exits_zero(self) -> None:
        proc = _run_register(["--help"], self.home)
        self.assertEqual(proc.returncode, 0)
        self.assertIn("--hooks-root", proc.stdout)
        self.assertIn("--python", proc.stdout)
        self.assertIn("--harnesses", proc.stdout)
        self.assertIn("--dry-run", proc.stdout)

    def test_antigravity_config_dir_override_and_agy_on_path_without_dir(self) -> None:
        # 1. AITOOLS_ANTIGRAVITY_CONFIG_DIR override honored
        custom_agy = self.root / "custom-agy-config"
        custom_agy.mkdir(parents=True)
        proc = _run_register(
            ["--hooks-root", str(self.hooks_root), "--python", self.python_exe],
            self.home,
            extra_env={"AITOOLS_ANTIGRAVITY_CONFIG_DIR": str(custom_agy)},
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")
        self.assertTrue((custom_agy / "hooks.json").is_file())
        self.assertFalse((self.home / ".gemini").exists())

        # 2. agy on PATH when ~/.gemini/config is absent MUST NOT create ~/.gemini/config
        fake_bin = self.root / "fake-bin"
        fake_bin.mkdir(parents=True)
        agy_bin = fake_bin / ("agy.cmd" if os.name == "nt" else "agy")
        agy_bin.write_text("@echo off\n" if os.name == "nt" else "#!/bin/sh\nexit 0\n", encoding="utf-8")
        if os.name != "nt":
            agy_bin.chmod(0o755)
        home_agy_cli = self.root / "home_agy_cli"
        home_agy_cli.mkdir(parents=True)
        hooks_agy_cli = home_agy_cli / ".aitools" / "hooks"
        _stage_hooks_root(hooks_agy_cli)

        proc2 = _run_register(
            ["--hooks-root", str(hooks_agy_cli), "--python", self.python_exe],
            home_agy_cli,
            path_val=str(fake_bin),
        )
        self.assertEqual(proc2.returncode, 0, f"stderr={proc2.stderr}\nstdout={proc2.stdout}")
        sum2 = json.loads(proc2.stdout)
        self.assertFalse((home_agy_cli / ".gemini" / "config").exists())
        self.assertTrue(any("agy" in w for w in sum2["warnings"]))

    def test_register_hooks_is_manifest_driven_with_zero_hardcoded_hook_ids(self) -> None:
        src_text = SCRIPT_PATH.read_text(encoding="utf-8")
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        for entry in manifest["hooks"]:
            hid = entry["id"]
            self.assertNotIn(hid, src_text, f"register-hooks.py must not hardcode hook id {hid!r}")
        for fname in manifest["retired"] + manifest["migrated_legacy"]:
            self.assertNotIn(fname, src_text, f"register-hooks.py must not hardcode legacy file {fname!r}")

    def test_partial_read_guard_registration_across_all_harnesses(self) -> None:
        """partial-read-guard registers on Antigravity, Cursor, Grok TUI, Gemini CLI; NEVER Claude Code."""
        (self.home / ".gemini" / "config").mkdir(parents=True)
        (self.home / ".cursor").mkdir(parents=True)

        proc = _run_register(
            [
                "--hooks-root",
                str(self.hooks_root),
                "--python",
                self.python_exe,
                "--harnesses",
                "claude-code,antigravity,cursor,grok-tui,gemini-cli",
            ],
            self.home,
        )
        self.assertEqual(proc.returncode, 0, f"stderr={proc.stderr}\nstdout={proc.stdout}")

        # 1. Antigravity: aitools-file_read -> PostToolUse matcher="read_file"
        agy_cfg = json.loads((self.home / ".gemini" / "config" / "hooks.json").read_text(encoding="utf-8"))
        self.assertIn("aitools-file_read", agy_cfg)
        self.assertEqual(agy_cfg["aitools-file_read"]["PostToolUse"][0]["matcher"], "read_file")
        self.assertIn("--group file_read", agy_cfg["aitools-file_read"]["PostToolUse"][0]["hooks"][0]["command"])

        # 2. Cursor: postToolUse matcher="Read" with --group file_read
        cur_cfg = json.loads((self.home / ".cursor" / "hooks.json").read_text(encoding="utf-8"))
        cur_read = [h for h in cur_cfg["hooks"]["postToolUse"] if h.get("matcher") == "Read"]
        self.assertEqual(len(cur_read), 1)
        self.assertIn("--group file_read", cur_read[0]["command"])

        # 3. Grok TUI: multiplexed PostToolUse matcher=""
        grok_cfg = json.loads((self.home / ".grok" / "hooks" / "aitools.json").read_text(encoding="utf-8"))
        self.assertEqual(len(grok_cfg["hooks"]["PostToolUse"]), 1)
        self.assertEqual(grok_cfg["hooks"]["PostToolUse"][0]["matcher"], "")

        # 4. Gemini CLI: AfterTool matcher="read_file" with 10000ms timeout
        gem_cfg = json.loads((self.home / ".gemini" / "settings.json").read_text(encoding="utf-8"))
        gem_read = [g for g in gem_cfg["hooks"]["AfterTool"] if g.get("matcher") == "read_file"]
        self.assertEqual(len(gem_read), 1)
        self.assertEqual(gem_read[0]["hooks"][0]["timeout"], 10000)
        self.assertIn("--group file_read", gem_read[0]["hooks"][0]["command"])

        # 5. Claude Code: PostToolUse strictly Write|Edit only (Review Focus #6)
        cc_cfg = json.loads((self.home / ".claude" / "settings.json").read_text(encoding="utf-8"))
        self.assertEqual([g["matcher"] for g in cc_cfg["hooks"]["PostToolUse"]], ["Write|Edit"])


def _setup_wrapper_env(
    test_home: Path,
    *,
    summary_file: Path,
    log_dir: Path,
    extra: dict[str, str] | None = None,
) -> dict[str, str]:
    """Build an isolated env for invoking scripts/setup-user-hooks.{sh,ps1}."""
    env = dict(os.environ)
    for var in (
        "AITOOLS_DRY_RUN",
        "AITOOLS_FORCE",
        "AITOOLS_ANTIGRAVITY_CONFIG_DIR",
        "AITOOLS_USER_REPO_PATH",
        "AITOOLS_PROFILE_FILE",
        "AITOOLS_MACHINE_ALIAS",
    ):
        env.pop(var, None)
    py_dir = str(Path(sys.executable).resolve().parent)
    cur_path = env.get("PATH", "")
    env["PATH"] = f"{py_dir}{os.pathsep}{cur_path}" if cur_path else py_dir
    env["HOME"] = str(test_home)
    env["USERPROFILE"] = str(test_home)
    env["AITOOLS_SUMMARY_FILE"] = str(summary_file)
    env["AITOOLS_LOG_DIR"] = str(log_dir)
    if extra:
        env.update(extra)
    return env


def _run_setup_user_hooks(
    args: list[str],
    test_home: Path,
    *,
    summary_file: Path,
    log_dir: Path,
    extra_env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run the platform-native scripts/setup-user-hooks wrapper under isolated TEST_HOME."""
    env = _setup_wrapper_env(test_home, summary_file=summary_file, log_dir=log_dir, extra=extra_env)
    if os.name == "nt":
        ps_args: list[str] = []
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--dry-run":
                ps_args.append("-DryRun")
            elif a == "--force":
                ps_args.append("-Force")
            elif a in ("--harness", "--harnesses") and i + 1 < len(args):
                ps_args.extend(["-Harness", args[i + 1]])
                i += 1
            elif a.startswith("--harness="):
                ps_args.extend(["-Harness", a.split("=", 1)[1]])
            elif a.startswith("--harnesses="):
                ps_args.extend(["-Harness", a.split("=", 1)[1]])
            elif a in ("--help", "-h"):
                ps_args.append("-Help")
            else:
                ps_args.append(a)
            i += 1
        cmd = [
            "pwsh",
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(REPO_ROOT / "scripts" / "setup-user-hooks.ps1"),
            *ps_args,
        ]
    else:
        cmd = ["bash", str(REPO_ROOT / "scripts" / "setup-user-hooks.sh"), *args]
    return subprocess.run(
        cmd,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        env=env,
        timeout=60,
        check=False,
    )


class TestTask13SetupAndParity(unittest.TestCase):
    """Task 13 tests: check-hook-parity v2, fail-fast ordering (Q-HAK-4), and wrapper e2e."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-t13-")
        self.root = Path(self._tmp.name).resolve()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_check_hook_parity_passes_on_manifest_v2(self) -> None:
        cmd = [
            sys.executable,
            str(REPO_ROOT / "scripts" / "check-hook-parity.py"),
            str(MANIFEST_PATH),
            str(REPO_ROOT / "scripts" / "setup-user-hooks.sh"),
            str(REPO_ROOT / "scripts" / "setup-user-hooks.ps1"),
            str(REPO_ROOT / "scripts" / "build-deploy.sh"),
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30, check=False)
        self.assertEqual(
            proc.returncode,
            0,
            f"check-hook-parity.py failed (rc={proc.returncode}):\nstdout={proc.stdout}\nstderr={proc.stderr}",
        )

        # Negative check: planted hardcoded hook filename in build-deploy.sh must fail exit 1
        bad_bd = self.root / "bad-build-deploy.sh"
        bad_bd.write_text(
            'HOOKS_MANIFEST="hooks-manifest.json"\nBAD="standing-order-guard.sh"\n',
            encoding="utf-8",
        )
        proc_bad = subprocess.run(
            [
                sys.executable,
                str(REPO_ROOT / "scripts" / "check-hook-parity.py"),
                str(MANIFEST_PATH),
                str(REPO_ROOT / "scripts" / "setup-user-hooks.sh"),
                str(REPO_ROOT / "scripts" / "setup-user-hooks.ps1"),
                str(bad_bd),
            ],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
        self.assertEqual(proc_bad.returncode, 1)
        self.assertIn("standing-order-guard.sh", proc_bad.stdout)

    def test_setup_user_hooks_fails_fast_when_aitools_hooks_missing(self) -> None:
        """Q-HAK-4: deterministic ordering -- exit 1 with ERROR and zero writes when prerequisites missing."""
        seed_bytes = b'{\n  "custom": "do-not-touch"\n}\n'

        # Case 1: ~/.aitools/hooks/ directory completely absent
        home1 = self.root / "home_no_hooks"
        (home1 / ".claude").mkdir(parents=True)
        settings1 = home1 / ".claude" / "settings.json"
        settings1.write_bytes(seed_bytes)
        sum1 = self.root / "sum1.txt"
        proc1 = _run_setup_user_hooks([], home1, summary_file=sum1, log_dir=self.root / "logs1")
        self.assertEqual(proc1.returncode, 1, f"stdout={proc1.stdout}\nstderr={proc1.stderr}")
        sum1_text = sum1.read_text(encoding="utf-8") if sum1.is_file() else ""
        combined1 = proc1.stdout + "\n" + proc1.stderr + "\n" + sum1_text
        self.assertIn("deploy-harness must run before setup-user-hooks", combined1)
        self.assertIn("ERROR|claude hooks|deploy-harness must run before setup-user-hooks|", sum1_text)
        self.assertEqual(settings1.read_bytes(), seed_bytes)

        # Case 2: ~/.aitools/hooks/ exists and register-hooks.py exists, but hooks-manifest.json missing
        home2 = self.root / "home_no_manifest"
        (home2 / ".claude").mkdir(parents=True)
        (home2 / ".aitools" / "hooks").mkdir(parents=True)
        (home2 / ".aitools" / "bin").mkdir(parents=True)
        shutil.copy2(SCRIPT_PATH, home2 / ".aitools" / "bin" / "register-hooks.py")
        settings2 = home2 / ".claude" / "settings.json"
        settings2.write_bytes(seed_bytes)
        sum2 = self.root / "sum2.txt"
        proc2 = _run_setup_user_hooks([], home2, summary_file=sum2, log_dir=self.root / "logs2")
        self.assertEqual(proc2.returncode, 1, f"stdout={proc2.stdout}\nstderr={proc2.stderr}")
        sum2_text = sum2.read_text(encoding="utf-8") if sum2.is_file() else ""
        self.assertIn("ERROR|claude hooks|deploy-harness must run before setup-user-hooks|", sum2_text)
        self.assertEqual(settings2.read_bytes(), seed_bytes)

        # Case 3: ~/.aitools/hooks/hooks-manifest.json exists, but ~/.aitools/bin/register-hooks.py missing
        home3 = self.root / "home_no_reg"
        (home3 / ".claude").mkdir(parents=True)
        _stage_hooks_root(home3 / ".aitools" / "hooks")
        settings3 = home3 / ".claude" / "settings.json"
        settings3.write_bytes(seed_bytes)
        sum3 = self.root / "sum3.txt"
        proc3 = _run_setup_user_hooks([], home3, summary_file=sum3, log_dir=self.root / "logs3")
        self.assertEqual(proc3.returncode, 1, f"stdout={proc3.stdout}\nstderr={proc3.stderr}")
        sum3_text = sum3.read_text(encoding="utf-8") if sum3.is_file() else ""
        self.assertIn("ERROR|claude hooks|deploy-harness must run before setup-user-hooks|", sum3_text)
        self.assertEqual(settings3.read_bytes(), seed_bytes)

    def test_setup_user_hooks_end_to_end_and_dry_run(self) -> None:
        """End-to-end setup-user-hooks.{sh,ps1}: --dry-run (0 writes), live multi-harness, idempotent rerun."""
        home = self.root / "home_e2e"
        hooks_root = home / ".aitools" / "hooks"
        bin_dir = home / ".aitools" / "bin"
        _stage_hooks_root(hooks_root)
        bin_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(SCRIPT_PATH, bin_dir / "register-hooks.py")

        # Prepare detected Tier-1 harness dirs and legacy/custom ~/.claude/hooks/
        (home / ".gemini" / "config").mkdir(parents=True)
        (home / ".cursor").mkdir(parents=True)
        legacy_dir = home / ".claude" / "hooks"
        legacy_dir.mkdir(parents=True)
        custom_hook = legacy_dir / "my-custom-hook.sh"
        custom_hook.write_text("#!/bin/sh\necho custom\n", encoding="utf-8")
        legacy_hook = legacy_dir / "standing-order-guard.sh"
        legacy_hook.write_text("#!/bin/sh\necho legacy\n", encoding="utf-8")

        # 1. --dry-run: exit 0, zero writes, legacy hook untouched
        sum_dry = self.root / "sum_dry.txt"
        proc_dry = _run_setup_user_hooks(
            ["--dry-run"], home, summary_file=sum_dry, log_dir=self.root / "logs_dry"
        )
        self.assertEqual(
            proc_dry.returncode,
            0,
            f"dry-run failed: stdout={proc_dry.stdout}\nstderr={proc_dry.stderr}",
        )
        self.assertFalse((home / ".claude" / "settings.json").exists())
        self.assertFalse((home / ".gemini" / "config" / "hooks.json").exists())
        self.assertFalse((home / ".cursor" / "hooks.json").exists())
        self.assertFalse((hooks_root / ".deployed-harnesses.json").exists())
        self.assertTrue(legacy_hook.is_file())
        self.assertTrue(custom_hook.is_file())
        sum_dry_text = sum_dry.read_text(encoding="utf-8") if sum_dry.is_file() else ""
        self.assertNotIn("ACTION|", sum_dry_text, f"Unexpected ACTION row in dry-run summary:\n{sum_dry_text}")

        # 2. Live run: registers Claude Code, Antigravity, Cursor; migrates legacy; preserves custom
        sum_live = self.root / "sum_live.txt"
        proc_live = _run_setup_user_hooks(
            [], home, summary_file=sum_live, log_dir=self.root / "logs_live"
        )
        self.assertEqual(
            proc_live.returncode,
            0,
            f"live run failed: stdout={proc_live.stdout}\nstderr={proc_live.stderr}",
        )
        cc_path = home / ".claude" / "settings.json"
        agy_path = home / ".gemini" / "config" / "hooks.json"
        cur_path = home / ".cursor" / "hooks.json"
        deployed_path = hooks_root / ".deployed-harnesses.json"

        self.assertTrue(cc_path.is_file())
        self.assertTrue(agy_path.is_file())
        self.assertTrue(cur_path.is_file())
        self.assertTrue(deployed_path.is_file())
        self.assertFalse((home / ".gemini" / "config" / "plugins" / "aitools" / "hooks.json").exists())

        deployed = json.loads(deployed_path.read_text(encoding="utf-8"))
        self.assertEqual(set(deployed["harnesses"]), {"claude-code", "antigravity", "cursor"})

        # Legacy migrated + backed up; unmanaged user hook preserved
        self.assertFalse(legacy_hook.exists())
        self.assertEqual(len(list(legacy_dir.glob("standing-order-guard.sh.bak.*"))), 1)
        self.assertTrue(custom_hook.is_file())
        self.assertEqual(custom_hook.read_text(encoding="utf-8"), "#!/bin/sh\necho custom\n")

        sum_live_text = sum_live.read_text(encoding="utf-8")
        self.assertIn("OK|claude hooks|", sum_live_text)
        self.assertIn("OK|antigravity hooks|", sum_live_text)
        self.assertIn("OK|cursor hooks|", sum_live_text)
        self.assertNotIn("ACTION|", sum_live_text, f"Unexpected ACTION row in live summary:\n{sum_live_text}")

        # 3. Second live run: idempotent (verified, exit 0)
        sum_rerun = self.root / "sum_rerun.txt"
        proc_rerun = _run_setup_user_hooks(
            [], home, summary_file=sum_rerun, log_dir=self.root / "logs_rerun"
        )
        self.assertEqual(
            proc_rerun.returncode,
            0,
            f"rerun failed: stdout={proc_rerun.stdout}\nstderr={proc_rerun.stderr}",
        )
        sum_rerun_text = sum_rerun.read_text(encoding="utf-8")
        self.assertIn("OK|claude hooks|verified", sum_rerun_text)
        self.assertIn("OK|antigravity hooks|verified", sum_rerun_text)
        self.assertIn("OK|cursor hooks|verified", sum_rerun_text)
        self.assertNotIn("ACTION|", sum_rerun_text, f"Unexpected ACTION row in rerun summary:\n{sum_rerun_text}")

    def test_resolve_home_platform_precedence_and_empty_harnesses_error(self) -> None:
        """PR #227 B-2 / NB-1 / NB-3: Windows USERPROFILE>HOME precedence, case-insensitive legacy, empty --harnesses."""
        mod = _load_register_module()
        env_both = {"HOME": "/posix/home", "USERPROFILE": "C:\\Users\\winuser"}
        self.assertEqual(mod._resolve_home(env_both, is_windows=False), Path("/posix/home"))
        self.assertEqual(mod._resolve_home(env_both, is_windows=True), Path("C:\\Users\\winuser"))

        hooks_root = self.root / "hooks_empty_arg"
        _stage_hooks_root(hooks_root)
        home = self.root / "home_empty_arg"
        home.mkdir(parents=True)

        # Empty explicit --harnesses must fail exit 1 (NB-3)
        proc_empty = _run_register(
            ["--hooks-root", str(hooks_root), "--python", sys.executable, "--harnesses", " , "],
            home,
        )
        self.assertEqual(proc_empty.returncode, 1)
        summary_empty = json.loads(proc_empty.stdout)
        self.assertTrue(any("empty --harnesses" in e for e in summary_empty["errors"]))

        # Case-insensitive legacy migration (NB-1) + user_actions key present (B-1)
        legacy_dir = home / ".claude" / "hooks"
        legacy_dir.mkdir(parents=True)
        mixed_case = legacy_dir / "Standing-Order-Guard.sh"
        mixed_case.write_text("#!/bin/sh\necho legacy\n", encoding="utf-8")
        proc_ok = _run_register(
            ["--hooks-root", str(hooks_root), "--python", sys.executable, "--harnesses", "claude-code"],
            home,
        )
        self.assertEqual(proc_ok.returncode, 0, proc_ok.stdout + proc_ok.stderr)
        summary_ok = json.loads(proc_ok.stdout)
        self.assertEqual(summary_ok["user_actions"], [])
        self.assertFalse(mixed_case.exists())
        self.assertIn("Standing-Order-Guard.sh", summary_ok["removed"])

    def test_register_plugin_ts_rollback_unlinks_newly_added_files(self) -> None:
        """Code Minor #5: multi-file plugin-ts rollback restores backed-up files AND unlinks newly added files."""
        mod = _load_register_module()
        home = self.root / "home_rollback"
        hooks_root = home / ".aitools" / "hooks"
        _stage_hooks_root(hooks_root)
        plugin_dir = home / ".config" / "opencode" / "plugins" / "aitools"
        plugin_dir.mkdir(parents=True)

        # Pre-existing package.json ONLY (no a-new-meta.json, no index.ts)
        orig_pkg_text = '{"name":"aitools-opencode-plugin","private":true,"version":"old"}\n'
        pkg_path = plugin_dir / "package.json"
        pkg_path.write_text(orig_pkg_text, encoding="utf-8")
        index_ts = plugin_dir / "index.ts"
        new_helper = plugin_dir / "a-new-meta.json"

        class _MultiFileAdapter:
            harness_id = "opencode"
            registration_mode = "plugin-ts"

            def generate_files(self, manifest: Any, hroot: Any, py: Any, plat: Any) -> dict[str, str]:
                return {
                    "a-new-meta.json": '{"helper":true}\n',
                    "package.json": '{"name":"aitools-opencode-plugin","private":true,"version":"new"}\n',
                    "index.ts": 'import { Plugin } from "@opencode/plugin";\nexport default Plugin.define({ id: "aitools", async setup() {} });\n',
                }

        orig_atomic_write = mod._atomic_write_text

        def _fail_on_index_write(target: Path, text: str) -> str | None:
            if target.name == "index.ts":
                return "simulated disk full on index.ts"
            return orig_atomic_write(target, text)

        mod._atomic_write_text = _fail_on_index_write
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
        try:
            ok = mod._register_plugin_ts(
                "opencode",
                _MultiFileAdapter(),
                {},
                hooks_root,
                os.path.abspath(sys.executable),
                "macos",
                index_ts,
                home,
                dry_run=False,
                summary=summary,
            )
        finally:
            mod._atomic_write_text = orig_atomic_write

        self.assertFalse(ok)
        self.assertTrue(any("simulated disk full" in e for e in summary["errors"]))
        # Backed-up package.json restored verbatim
        self.assertEqual(pkg_path.read_text(encoding="utf-8"), orig_pkg_text)
        # Newly written file that did NOT exist in backup MUST be unlinked
        self.assertFalse(
            new_helper.exists(),
            f"Rollback leaked newly created file absent from backup: {new_helper}",
        )
        self.assertFalse(index_ts.exists())


_LOG_TIMESTAMP_RE = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z")


class TestSetupUserHooksHarnessesAlias(unittest.TestCase):
    """-Harnesses is an alias of -Harness in setup-user-hooks.ps1, as --harnesses is in the .sh."""

    PS1_PATH = REPO_ROOT / "scripts" / "setup-user-hooks.ps1"

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="ait-harnesses-alias-")
        self.root = Path(self._tmp.name).resolve()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    @unittest.skipUnless(shutil.which("pwsh"), "pwsh not on PATH: setup-user-hooks.ps1 parameter check skipped")
    def test_ps1_harness_parameter_declares_harnesses_alias(self) -> None:
        """Read the parameter metadata of the .ps1 without running it (works on every OS)."""
        probe = (
            "$cmd = Get-Command -Name $env:AIT_TEST_PS1 -ErrorAction Stop; "
            "$p = $cmd.Parameters['Harness']; "
            "[Console]::WriteLine((ConvertTo-Json -Compress @{ "
            "type = $p.ParameterType.FullName; aliases = @($p.Aliases); "
            "names = @($cmd.Parameters.Keys | Sort-Object) }))"
        )
        env = dict(os.environ)
        env["AIT_TEST_PS1"] = str(self.PS1_PATH)
        proc = subprocess.run(
            ["pwsh", "-NoProfile", "-NonInteractive", "-Command", probe],
            capture_output=True,
            text=True,
            env=env,
            timeout=60,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"stdout={proc.stdout}\nstderr={proc.stderr}")
        meta = json.loads(proc.stdout.strip().splitlines()[-1])
        self.assertEqual(meta["type"], "System.String")
        self.assertIn("Harnesses", meta["aliases"], f"-Harness aliases: {meta['aliases']}")
        self.assertIn("Harness", meta["names"])
        self.assertNotIn("Harnesses", meta["names"], "the parameter name must stay -Harness")

    def test_harnesses_spelling_behaves_like_harness_on_native_wrapper(self) -> None:
        """Dry-run the platform-native wrapper with both spellings for codex: same exit and summary."""
        home = self.root / "home"
        _stage_hooks_root(home / ".aitools" / "hooks")
        (home / ".aitools" / "bin").mkdir(parents=True)
        shutil.copy2(SCRIPT_PATH, home / ".aitools" / "bin" / "register-hooks.py")
        (home / ".codex").mkdir(parents=True)

        if os.name == "nt":
            spellings = (["-DryRun", "-Harness", "codex"], ["-DryRun", "-Harnesses", "codex"])
            base = ["pwsh", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(self.PS1_PATH)]
        else:
            spellings = (["--dry-run", "--harness", "codex"], ["--dry-run", "--harnesses", "codex"])
            base = ["bash", str(REPO_ROOT / "scripts" / "setup-user-hooks.sh")]

        results = []
        for idx, args in enumerate(spellings):
            summary_file = self.root / f"sum{idx}.txt"
            env = _setup_wrapper_env(home, summary_file=summary_file, log_dir=self.root / f"logs{idx}")
            proc = subprocess.run(
                [*base, *args],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                env=env,
                timeout=60,
                check=False,
            )
            summary = summary_file.read_text(encoding="utf-8") if summary_file.is_file() else ""
            results.append((args, proc, summary))

        (args_a, proc_a, sum_a), (args_b, proc_b, sum_b) = results
        detail = (
            f"{args_a}: rc={proc_a.returncode}\nstdout={proc_a.stdout}\nstderr={proc_a.stderr}\nsummary={sum_a}\n"
            f"{args_b}: rc={proc_b.returncode}\nstdout={proc_b.stdout}\nstderr={proc_b.stderr}\nsummary={sum_b}"
        )
        self.assertEqual(proc_a.returncode, 0, detail)
        self.assertEqual(proc_b.returncode, 0, detail)
        self.assertIn("codex hooks", sum_a, detail)
        self.assertEqual(sum_a, sum_b, detail)
        self.assertEqual(
            _LOG_TIMESTAMP_RE.sub("<ts>", proc_a.stdout + proc_a.stderr),
            _LOG_TIMESTAMP_RE.sub("<ts>", proc_b.stdout + proc_b.stderr),
            detail,
        )
        self.assertFalse((home / ".codex" / "hooks.json").exists(), "dry run must not write codex hooks.json")


if __name__ == "__main__":
    unittest.main()
