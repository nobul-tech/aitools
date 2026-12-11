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
    Scope: Tests for scripts/register-hooks.py and shared/hooks/hooks-manifest.json.
    NOT setup-user-hooks.{sh,ps1} wrappers or build-deploy.sh (Task 13).
    Audience: Wave 3 Task 12 implementers, CI across macOS/Linux/Windows, and reviewers.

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
        for hid in ("claude-code", "antigravity", "cursor", "grok-tui", "codex", "gemini-cli"):
            self.assertIn(hid, harnesses, f"Missing harness metadata for {hid}")
            h = harnesses[hid]
            self.assertIn(h.get("tier"), (1, 2))
            self.assertIn("posix", h.get("configPath", {}))
            self.assertIn("windows", h.get("configPath", {}))
            self.assertIn("detectPath", h)
            self.assertIn(h.get("timeoutUnit"), ("seconds", "milliseconds"))
            self.assertIsInstance(h.get("supportsSessionEnd"), bool)

    def test_all_16_python_modules_and_legacy_workflow_registered(self) -> None:
        hooks = self.manifest["hooks"]
        registered_modules = {
            h["module"] for h in hooks if isinstance(h, dict) and isinstance(h.get("module"), str)
        }
        expected_modules = {
            f"ait_hooks.hooks.{p.stem}"
            for p in (SHARED_HOOKS_DIR / "ait_hooks" / "hooks").glob("*.py")
            if p.name != "__init__.py"
        }
        self.assertEqual(len(expected_modules), 16)
        self.assertEqual(registered_modules, expected_modules)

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
                for h_new in ("antigravity", "cursor", "grok-tui", "codex", "gemini-cli"):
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
        self.root = Path(self._tmp.name)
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
        agy_cfg = json.loads(agy_path.read_text(encoding="utf-8"))
        self.assertIn("aitools-pre_model", agy_cfg)
        self.assertIn("PreInvocation", agy_cfg["aitools-pre_model"])

        # Verify Cursor postToolUse includes blanket drain entry alongside Write fixup
        cur_cfg = json.loads(cur_path.read_text(encoding="utf-8"))
        self.assertEqual(cur_cfg["version"], 1)
        self.assertIn("postToolUse", cur_cfg["hooks"])
        post_handlers = cur_cfg["hooks"]["postToolUse"]
        self.assertTrue(any("matcher" not in h for h in post_handlers))
        self.assertTrue(any(h.get("matcher") == "Write" for h in post_handlers))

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
        self.assertIn(str(self.hooks_root / "dispatch.py").replace("\\", "/"), cc_cmd)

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
            agy_run = subprocess.run(
                ["cmd", "/c", agy_cmd],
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


if __name__ == "__main__":
    unittest.main()
