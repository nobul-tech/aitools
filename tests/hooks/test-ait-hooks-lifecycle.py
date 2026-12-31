#!/usr/bin/env python3
"""test-ait-hooks-lifecycle.py -- TDD unit & E2E tests for Tasks 9, 10 & 11b lifecycle/stop/audit hooks.

Purpose: Verify Task 9 of plans/harness-agnostic-hooks/implementation-plan.md
(v1.2) with full PR #205 (B-1/B-3/B-5/NB-6/NB-8/NB-9), #195, and #196 parity
and cross-platform Windows/POSIX safety:
- session_start_init.py: single harness-db.py registration (init once + session
  start once), installed-only bin resolution (never project scripts/), scratch
  dir creation (full ID, legacy 10-char reuse, mktemp fallback on unsafe/empty
  ID), stale dir (>24h) count without deletion, latest dated handoff discovery,
  .scratch/.current-session written ONLY for claude-code (never Antigravity or
  Cursor), Session Commander identity line, and decoupled #195 compact
  verification slot.
- compaction_handoff.py: all 5 events (Stop, PreCompact, PostCompact,
  SessionStart(compact), PostToolUse), PR #205 B-1 (symlink/0755 rejection,
  ignoring arbitrary external paths inside <id>.pending), B-3 (nested
  session_id inside toolInput/toolResult cannot hijack delivery), B-5 (explicit
  null/"" subagentType stays main-session), NB-6 (2nd compaction within 30 min
  without PreCompact writes a fresh record), NB-8 (dangling .pending symlink),
  NB-9 (0600 file / 0700 dir modes on POSIX), O_EXCL once-only parallel
  delivery & sticky .delivered guard, 7-day pruning, 1,500/2,000-char caps,
  and hook_fire telemetry (src: "chf").
- session_catchup.py: Review Focus #1 / #196 installed-only execution (traps
  in <project>/scripts/ait-harvest.py NEVER run), catchup --deadline 10 args,
  and immediate skip when AITOOLS_DEPLOY_IN_PROGRESS is set.
- dashboard_serve.py: installed aitools dashboard --background --project-root
  invocation (never <project>/scripts/generate-dashboard.py), graceful handling
  when aitools is missing or fails.

Isolation: All tests run inside temporary directories with isolated HOME,
TMPDIR, and project roots. Nothing touches real HOME, /tmp, or repo .scratch/.

Usage: python3 tests/hooks/test-ait-hooks-lifecycle.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import io
import json
import os
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

import dispatch
from ait_hooks.adapters.claude_code import ClaudeCodeAdapter
from ait_hooks.hooks import (
    command_channel_stop,
    compaction_handoff,
    dashboard_serve,
    harness_db_sessionend,
    harvest_session,
    intelligence_stop,
    session_archive,
    session_catchup,
    session_start_init,
    subagent_skills_list,
    tool_ops_session_audit,
)
from ait_hooks.ir import CanonicalEvent
from ait_hooks.lib import transcript_parsers
from ait_hooks.runtime import build_runtime_context
from ait_hooks.state import state_dir_path


def _make_git_repo(repo_dir: Path) -> None:
    """Initialize a minimal git repo with local identity."""
    repo_dir.mkdir(parents=True, exist_ok=True)
    for args in (
        ["git", "init", "-q"],
        ["git", "config", "user.email", "test@example.com"],
        ["git", "config", "user.name", "Test User"],
    ):
        proc = subprocess.run(args, cwd=str(repo_dir), capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise RuntimeError(f"{args} failed: {proc.stderr}")


def _write_manifest(hooks_root: Path, hooks: list[dict[str, Any]]) -> None:
    hooks_root.mkdir(parents=True, exist_ok=True)
    manifest = {"schemaVersion": "2.0", "hooks": hooks}
    (hooks_root / "hooks-manifest.json").write_text(
        json.dumps(manifest, indent=2),
        encoding="utf-8",
        newline="\n",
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


class SessionStartInitTests(unittest.TestCase):
    """Tests for consolidated session_start_init.py."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.bin_dir = self.home / ".aitools" / "bin"
        self.bin_dir.mkdir(parents=True)
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code", cwd: Path | None = None):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=cwd or self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def _write_fake_harness_db(self, log_file: Path, mode: str = "ok") -> Path:
        helper = self.bin_dir / "harness-db.py"
        script = (
            "import json, os, sys\n"
            f"log_path = {str(log_file)!r}\n"
            f"mode = {mode!r}\n"
            "with open(log_path, 'a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps(sys.argv[1:]) + '\\n')\n"
            "cmd = sys.argv[1] if len(sys.argv) > 1 else ''\n"
            "if cmd == 'init':\n"
            "    print('init: starting')\n"
            "    if mode == 'fail-init':\n"
            "        sys.stderr.write('sqlite3.OperationalError: disk I/O error\\n')\n"
            "        sys.exit(1)\n"
            "    if mode == 'warn':\n"
            "        sys.stderr.write('WARNING: harness DB schema newer\\n')\n"
            "    print('Harness databases initialized.')\n"
            "elif cmd == 'session':\n"
            "    if mode == 'fail-start':\n"
            "        sys.stderr.write('ERROR: session table locked\\n')\n"
            "        sys.exit(1)\n"
            "    print('Session started: ' + sys.argv[4])\n"
        )
        helper.write_text(script, encoding="utf-8", newline="\n")
        return helper

    def test_session_start_init_registers_harness_db_once(self) -> None:
        """Consolidated init calls harness-db.py init ONCE and session start ONCE,
        creates scratch dir, reports stale dirs & latest dated handoff, writes
        .current-session ONLY for claude-code, and emits commander + scratch lines."""
        inv_log = self.tmp_path / "hdb-calls.jsonl"
        self._write_fake_harness_db(inv_log, mode="ok")

        # Plant a malicious project-local scripts/harness-db.py trap (#196)
        trap_marker = self.tmp_path / "hdb-hijacked.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "harness-db.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        # Create one stale session dir (>24h old) and one fresh one
        scratch = self.repo / ".scratch"
        stale_dir = scratch / "session-stale0001"
        fresh_dir = scratch / "session-fresh0001"
        stale_dir.mkdir(parents=True)
        fresh_dir.mkdir(parents=True)
        old_ts = time.time() - (26 * 3600)
        os.utime(stale_dir, (old_ts, old_ts))

        # Create dated + undated handoffs + non-md + subdir (issue #138)
        handoffs = self.repo / ".aitools" / "channel" / "handoffs"
        handoffs.mkdir(parents=True)
        (handoffs / "handoff-legacy.md").write_text("legacy\n", encoding="utf-8", newline="\n")
        (handoffs / "2026-06-21_session-46ee1c2b-1_handoff.md").write_text("older\n", encoding="utf-8", newline="\n")
        (handoffs / "2026-10-22_10cf255a-c.md").write_text("newest\n", encoding="utf-8", newline="\n")
        (handoffs / ".gitkeep").write_text("", encoding="utf-8", newline="\n")
        (handoffs / "2026-12-31_missions").mkdir()

        sid = "abcdef1234-5678-90ab-cdef-000000000001"
        ev = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id=sid,
            cwd=str(self.repo),
            session_source="startup",
        )
        verdict = session_start_init.evaluate(ev, self._ctx("claude-code"), {})

        self.assertEqual(verdict.hook_id, "session-start-init")
        self.assertEqual(verdict.action, "allow")
        self.assertFalse(trap_marker.exists(), "project scripts/harness-db.py must never run")

        # Verify harness-db.py init called ONCE and session start called ONCE
        calls = [json.loads(line) for line in inv_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        init_calls = [c for c in calls if c and c[0] == "init"]
        start_calls = [c for c in calls if len(c) >= 2 and c[0] == "session" and c[1] == "start"]
        self.assertEqual(len(init_calls), 1, f"expected init once, got {calls}")
        self.assertEqual(len(start_calls), 1, f"expected session start once, got {calls}")
        self.assertIn("--id", start_calls[0])
        self.assertIn(sid, start_calls[0])

        # Verify output contents and ordering
        self.assertIn("Stale scratch dirs: 1 (older than 24h, run cleanup manually)", verdict.context)
        self.assertIn("Handoff available: 2026-10-22_10cf255a-c.md (3 total in", verdict.context)
        self.assertNotIn("Handoff available: handoff-legacy.md", verdict.context)
        self.assertIn(f"Harness DB: session {sid} registered", verdict.context)
        self.assertIn("This is Session Commander abcdef1234.", verdict.context)
        self.assertIn("Session scratch directory:", verdict.context)
        last_line = verdict.context.strip().splitlines()[-1]
        self.assertTrue(last_line.startswith("Session scratch directory: "))
        self.assertIn(f"session-{sid}", last_line)

        # Verify stale dir was NOT deleted
        self.assertTrue(stale_dir.is_dir())

        # Verify full-id scratch dir and .current-session created for claude-code
        expected_dir = self.repo / ".scratch" / f"session-{sid}"
        self.assertTrue(expected_dir.is_dir())
        ptr_file = self.repo / ".scratch" / ".current-session"
        self.assertTrue(ptr_file.is_file())
        self.assertEqual(Path(ptr_file.read_text(encoding="utf-8").strip()).resolve(), expected_dir.resolve())

    def test_current_session_not_written_for_antigravity_or_cursor(self) -> None:
        """Antigravity and Cursor MUST NOT create or overwrite .scratch/.current-session."""
        ptr_file = self.repo / ".scratch" / ".current-session"
        ptr_file.parent.mkdir(parents=True, exist_ok=True)
        existing_cc_target = str(self.repo / ".scratch" / "session-live-claude-session")
        ptr_file.write_text(existing_cc_target, encoding="utf-8", newline="\n")

        for harness_id, sid in (("antigravity", "agy-conv-9999"), ("cursor", "cur-conv-8888")):
            with self.subTest(harness=harness_id):
                ev = CanonicalEvent(
                    harness=harness_id,
                    event="session_start",
                    session_id=sid,
                    cwd=str(self.repo),
                )
                verdict = session_start_init.evaluate(ev, self._ctx(harness_id), {})
                self.assertEqual(verdict.action, "allow")
                self.assertTrue((self.repo / ".scratch" / f"session-{sid}").is_dir())
                self.assertEqual(ptr_file.read_text(encoding="utf-8"), existing_cc_target)
                self.assertIn(f"Session scratch directory:", verdict.context)
                self.assertIn(f"This is Session Commander {sid[:10]}.", verdict.context)

        # Also verify fresh repo without .current-session does NOT create one for Antigravity
        fresh_repo = self.tmp_path / "fresh_repo"
        _make_git_repo(fresh_repo)
        ev_agy = CanonicalEvent(
            harness="antigravity",
            event="session_start",
            session_id="agy-fresh-1",
            cwd=str(fresh_repo),
        )
        session_start_init.evaluate(ev_agy, self._ctx("antigravity", cwd=fresh_repo), {})
        self.assertFalse((fresh_repo / ".scratch" / ".current-session").exists())

    def test_legacy_10char_reuse_and_unsafe_id_mktemp_fallback(self) -> None:
        """Reuses existing legacy 10-char dir; falls back to mktemp inside .scratch on unsafe/empty ID."""
        lsid = "fedcba9876-5432-10fe-dcba-000000000002"
        legacy_dir = self.repo / ".scratch" / "session-fedcba9876"
        legacy_dir.mkdir(parents=True)

        ev_legacy = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id=lsid,
            cwd=str(self.repo),
        )
        v_legacy = session_start_init.evaluate(ev_legacy, self._ctx("claude-code"), {})
        self.assertIn("session-fedcba9876", v_legacy.context)
        self.assertFalse((self.repo / ".scratch" / f"session-{lsid}").exists())

        for bad_id in ("../escape", "", "..", "a/b"):
            with self.subTest(bad_id=bad_id):
                ev_bad = CanonicalEvent(
                    harness="claude-code",
                    event="session_start",
                    session_id=bad_id,
                    cwd=str(self.repo),
                )
                v_bad = session_start_init.evaluate(ev_bad, self._ctx("claude-code"), {})
                self.assertEqual(v_bad.action, "allow")
                self.assertFalse((self.tmp_path / "escape").exists())
                self.assertFalse((self.repo / "escape").exists())
                ptr = Path((self.repo / ".scratch" / ".current-session").read_text(encoding="utf-8").strip())
                self.assertTrue(ptr.name.startswith("session-"))
                self.assertEqual(ptr.parent.resolve(), (self.repo / ".scratch").resolve())

    def test_harness_db_failure_reporting_and_compact_slot_decoupled(self) -> None:
        """Reports honest NOT registered on init/start failure; #195 compact slot stays decoupled."""
        inv_log = self.tmp_path / "hdb-fail.jsonl"
        self._write_fake_harness_db(inv_log, mode="fail-init")
        sid = "failinit01-aaaa"
        ev = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id=sid,
            cwd=str(self.repo),
            session_source="startup",
        )
        v = session_start_init.evaluate(ev, self._ctx("claude-code"), {})
        self.assertEqual(v.action, "allow")
        self.assertIn("disk I/O error", v.context)
        self.assertIn(f"Harness DB: session {sid} NOT registered (harness-db.py init failed", v.context)
        self.assertNotIn(f"session {sid} registered", v.context)

        self._write_fake_harness_db(inv_log, mode="fail-start")
        v2 = session_start_init.evaluate(ev, self._ctx("claude-code"), {})
        self.assertIn("session table locked", v2.context)
        self.assertIn(f"Harness DB: session {sid} NOT registered (harness-db.py session start failed", v2.context)

        # #195 decoupled compact verification slot: does NOT create/read compaction state
        tmp_iso = self.tmp_path / "comp-iso"
        tmp_iso.mkdir()
        ev_compact = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id="compact-slot-1",
            cwd=str(self.repo),
            session_source="compact",
        )
        with mock.patch.dict(os.environ, {"TMPDIR": str(tmp_iso)}):
            v_comp = session_start_init.evaluate(
                ev_compact,
                self._ctx("claude-code"),
                {"compact_verification_prompt": "Verify active plan and open RFIs (#195)."},
            )
        self.assertEqual(v_comp.action, "allow")
        self.assertTrue(v_comp.metadata.get("compact_verification_slot"))
        self.assertIn("Verify active plan and open RFIs (#195).", v_comp.context)
        # Must NOT touch compaction state directory
        self.assertEqual(list(tmp_iso.iterdir()), [])


class CompactionHandoffTests(unittest.TestCase):
    """Tests for 5-event compaction_handoff.py and PR #205 security invariants."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.skill_file = self.home / ".claude" / "skills" / "handoff" / "SKILL.md"
        self.skill_file.parent.mkdir(parents=True)
        self.skill_file.write_text("---\nname: handoff\n---\n", encoding="utf-8", newline="\n")
        self.grok_home = self.tmp_path / "grok_home"
        self.grok_home.mkdir()
        self.state_tmp = self.tmp_path / "state_tmp"
        self.state_tmp.mkdir()
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"
        self.tx_file = self.tmp_path / "transcripts" / "session one.jsonl"
        self.tx_file.parent.mkdir(parents=True)
        self.tx_file.write_text("{}\n", encoding="utf-8", newline="\n")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code"):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def _cfg(self, extra_env: dict[str, str] | None = None) -> dict[str, Any]:
        env: dict[str, str] = {"GROK_HOME": str(self.grok_home), "GROK_HOOK_EVENT": "", "GROK_SESSION_ID": ""}
        if extra_env:
            env.update(extra_env)
        return {"tmp_root": str(self.state_tmp), "env": env}

    def _state_dir(self) -> Path:
        return state_dir_path("compaction", tmp_root=self.state_tmp)

    def test_compaction_handoff_five_events_and_security_invariants(self) -> None:
        """Review Focus #6 / PR #205 parity across all 5 events and B-1/B-3/B-5/NB-6/NB-8/NB-9."""
        sd = self._state_dir()
        adapter = ClaudeCodeAdapter()

        # --- 1. STOP: saves atomic 0600 LF reply, respects stop_reason & B-5 null/"" subagentType ---
        msg_with_unicode = 'HANDOFF He said "hi" C:\\path\\x\r\nline2 \u00e9 \U0001f600 tab\tend'
        ev_stop = CanonicalEvent(
            harness="claude-code",
            event="stop",
            session_id="c1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
            stop_reason="",
            subagent_context_type="",
            last_assistant_message=msg_with_unicode,
        )
        v_stop = compaction_handoff.evaluate(ev_stop, self._ctx("claude-code"), self._cfg())
        self.assertEqual(v_stop.action, "allow")
        self.assertEqual(v_stop.context, "")
        self.assertEqual(v_stop.reason, "")
        self.assertEqual(
            v_stop.telemetry,
            [{"type": "hook_fire", "src": "chf", "d": {"event": "Stop", "harness": "claude"}}],
        )
        reply_file = sd / "c1.last-reply.txt"
        self.assertTrue(reply_file.is_file())
        self.assertEqual(reply_file.read_bytes(), msg_with_unicode.replace("\r\n", "\n").encode("utf-8"))
        self.assertEqual(list(sd.glob("*.tmp.*")), [])
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE(reply_file.stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(sd.stat().st_mode), 0o700)

        # B-5: explicit JSON "subagentType": null and "subagent_type": "" stay main-session
        for sid_b5, extra in (("b5null", {"subagentType": None}), ("b5emp", {"subagent_type": ""})):
            raw_b5 = {
                "hook_event_name": "Stop",
                "session_id": sid_b5,
                "cwd": str(self.repo),
                "reason": "end_turn",
                "lastAssistantMessage": f"reply-{sid_b5}",
                **extra,
            }
            ev_b5 = adapter.parse_input(raw_b5, "Stop", {})
            self.assertEqual(ev_b5.subagent_context_type, "")
            v_b5 = compaction_handoff.evaluate(ev_b5, self._ctx("claude-code"), self._cfg({"GROK_HOOK_EVENT": "stop"}))
            self.assertEqual(v_b5.action, "allow")
            self.assertEqual(v_b5.context, "")
            self.assertEqual((sd / f"{sid_b5}.last-reply.txt").read_text(encoding="utf-8"), f"reply-{sid_b5}")

        # Skip shutdown / channel_closed / non-empty subagentType / empty message
        for bad_ev in (
            CanonicalEvent(harness="grok-tui", event="stop", session_id="skip1", stop_reason="shutdown", last_assistant_message="x"),
            CanonicalEvent(harness="grok-tui", event="stop", session_id="skip2", stop_reason="channel_closed", last_assistant_message="x"),
            CanonicalEvent(harness="grok-tui", event="stop", session_id="skip3", stop_reason="end_turn", subagent_context_type="general-purpose", last_assistant_message="x"),
            CanonicalEvent(harness="claude-code", event="stop", session_id="skip4", stop_reason="", last_assistant_message=""),
        ):
            v_skip = compaction_handoff.evaluate(bad_ev, self._ctx(bad_ev.harness), self._cfg())
            self.assertEqual(v_skip.action, "allow")
            self.assertEqual(v_skip.context, "")
            self.assertEqual(v_skip.telemetry, [])
            self.assertFalse((sd / f"{bad_ev.session_id}.last-reply.txt").exists())

        # --- 2. PRE_COMPACT: snapshots reply, writes <id>.json, prunes >7d, emits <=1,500 plain stdout ---
        old_json = sd / "old.json"
        old_reply = sd / "old.last-reply.txt"
        keep_file = sd / "keep.txt"
        for p in (old_json, old_reply, keep_file):
            p.write_text("old", encoding="utf-8", newline="\n")
            old_ts = time.time() - (9 * 86400)
            os.utime(p, (old_ts, old_ts))

        ev_pre = CanonicalEvent(
            harness="claude-code",
            event="pre_compact",
            session_id="c1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
            compact_trigger="manual",
        )
        v_pre = compaction_handoff.evaluate(ev_pre, self._ctx("claude-code"), self._cfg())
        self.assertEqual(v_pre.action, "allow")
        self.assertEqual(v_pre.metadata.get("claude_style"), "plain_stdout")
        self.assertLessEqual(len(v_pre.context), 1500)
        self.assertIn("aitools compaction-handoff:", v_pre.context)
        self.assertIn("c1.precompact-reply.txt", v_pre.context)
        self.assertIn(str(self.tx_file), v_pre.context)
        self.assertEqual(
            v_pre.telemetry,
            [{"type": "hook_fire", "src": "chf", "d": {"event": "PreCompact", "harness": "claude"}}],
        )

        # Verify record schema and snapshot content
        rec = json.loads((sd / "c1.json").read_text(encoding="utf-8"))
        self.assertEqual(rec["session_id"], "c1")
        self.assertEqual(rec["harness"], "claude")
        self.assertEqual(rec["trigger"], "manual")
        self.assertEqual(rec["transcript_path"], str(self.tx_file))
        self.assertEqual(rec["written_by"], "PreCompact")
        self.assertIs(rec["delivered"], False)
        self.assertTrue(rec["snapshot"].endswith("c1.precompact-reply.txt"))
        self.assertTrue(bool(rec["reply_saved_at"]))
        self.assertEqual((sd / "c1.precompact-reply.txt").read_bytes(), (sd / "c1.last-reply.txt").read_bytes())

        # Verify 7-day prune removed old hook files and kept unrelated keep.txt
        self.assertFalse(old_json.exists())
        self.assertFalse(old_reply.exists())
        self.assertTrue(keep_file.exists())

        # Claude Code PostCompact does nothing and creates NO .pending
        ev_cc_post = CanonicalEvent(
            harness="claude-code",
            event="post_compact",
            session_id="c1",
            cwd=str(self.repo),
            compact_trigger="manual",
        )
        v_cc_post = compaction_handoff.evaluate(ev_cc_post, self._ctx("claude-code"), self._cfg())
        self.assertEqual(v_cc_post.context, "")
        self.assertEqual(v_cc_post.telemetry, [])
        self.assertFalse((sd / "c1.pending").exists())

        # --- 3. SESSION_START(compact): delivers factual <=2,000 note once, marks delivered: true ---
        # Non-compact source is silent
        ev_startup = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id="c1",
            cwd=str(self.repo),
            session_source="startup",
        )
        v_startup = compaction_handoff.evaluate(ev_startup, self._ctx("claude-code"), self._cfg())
        self.assertEqual(v_startup.context, "")
        self.assertEqual(v_startup.telemetry, [])

        # Plant a leftover .pending to confirm SessionStart(compact) removes it
        (sd / "c1.pending").write_text(str(sd / "c1.json") + "\n", encoding="utf-8", newline="\n")
        ev_ss = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id="c1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
            session_source="compact",
        )
        v_ss = compaction_handoff.evaluate(ev_ss, self._ctx("claude-code"), self._cfg())
        self.assertEqual(v_ss.action, "allow")
        self.assertLessEqual(len(v_ss.context), 2000)
        self.assertIn("[compaction-handoff]", v_ss.context)
        self.assertIn("(manual compaction)", v_ss.context)
        self.assertIn("c1.precompact-reply.txt", v_ss.context)
        self.assertIn(str(self.skill_file), v_ss.context)
        self.assertNotIn("Grok Build", v_ss.context)
        self.assertFalse((sd / "c1.pending").exists())
        rec_after = json.loads((sd / "c1.json").read_text(encoding="utf-8"))
        self.assertIs(rec_after["delivered"], True)

        # Second SessionStart(compact) within 30 min does NOT reuse already-delivered record
        v_ss2 = compaction_handoff.evaluate(ev_ss, self._ctx("claude-code"), self._cfg())
        self.assertIn("time and trigger not recorded", v_ss2.context)
        self.assertNotIn("saved word for word", v_ss2.context)

        # --- 4 & 5. GROK BUILD: PostCompact -> PostToolUse once-only O_EXCL delivery + NB-6 ---
        ev_g_stop = CanonicalEvent(
            harness="grok-tui",
            event="stop",
            session_id="g1",
            cwd=str(self.repo),
            stop_reason="end_turn",
            last_assistant_message="grok reply one",
        )
        compaction_handoff.evaluate(ev_g_stop, self._ctx("grok-tui"), self._cfg())

        ev_g_pre = CanonicalEvent(
            harness="grok-tui",
            event="pre_compact",
            session_id="g1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
            compact_trigger="manual",
        )
        compaction_handoff.evaluate(ev_g_pre, self._ctx("grok-tui"), self._cfg())

        ev_g_post = CanonicalEvent(
            harness="grok-tui",
            event="post_compact",
            session_id="g1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
            compact_trigger="manual",
        )
        v_g_post = compaction_handoff.evaluate(ev_g_post, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_g_post.context, "")
        self.assertTrue((sd / "g1.pending").is_file())

        ev_g_ptu = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="g1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
        )
        v_g_ptu = compaction_handoff.evaluate(ev_g_ptu, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_g_ptu.action, "allow")
        self.assertLessEqual(len(v_g_ptu.context), 2000)
        self.assertIn("(manual compaction)", v_g_ptu.context)
        self.assertIn("Grok Build's compaction does not keep that reply.", v_g_ptu.context)
        self.assertIn("g1.precompact-reply.txt", v_g_ptu.context)
        self.assertFalse((sd / "g1.pending").exists())
        self.assertFalse((sd / "g1.delivered").exists())
        self.assertIs(json.loads((sd / "g1.json").read_text(encoding="utf-8"))["delivered"], True)

        # Next PostToolUse is silent (fast path, no telemetry)
        v_g_ptu2 = compaction_handoff.evaluate(ev_g_ptu, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_g_ptu2.context, "")
        self.assertEqual(v_g_ptu2.telemetry, [])

        # NB-6: 2nd compaction within 30 min without PreCompact writes a fresh record
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="stop",
                session_id="g1",
                cwd=str(self.repo),
                stop_reason="end_turn",
                last_assistant_message="grok reply two",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_compact",
                session_id="g1",
                cwd=str(self.repo),
                transcript_path=str(self.tx_file),
                compact_trigger="auto",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        v_nb6 = compaction_handoff.evaluate(ev_g_ptu, self._ctx("grok-tui"), self._cfg())
        self.assertIn("(auto compaction)", v_nb6.context)
        self.assertEqual((sd / "g1.precompact-reply.txt").read_text(encoding="utf-8"), "grok reply two")

        # Sticky .delivered guard when .pending already claimed (simulates parallel tool call or failed unlink)
        (sd / "g6.pending").write_text(str(sd / "g6.json") + "\n", encoding="utf-8", newline="\n")
        (sd / "g6.delivered").write_text("", encoding="utf-8", newline="\n")
        ev_g6_ptu = CanonicalEvent(harness="grok-tui", event="post_tool_use", session_id="g6", cwd=str(self.repo))
        v_g6_blocked = compaction_handoff.evaluate(ev_g6_ptu, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_g6_blocked.context, "")
        self.assertEqual(v_g6_blocked.telemetry, [])
        # Next PostCompact removes old .delivered and re-arms delivery
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_compact",
                session_id="g6",
                cwd=str(self.repo),
                compact_trigger="manual",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        self.assertFalse((sd / "g6.delivered").exists())
        v_g6_ok = compaction_handoff.evaluate(ev_g6_ptu, self._ctx("grok-tui"), self._cfg())
        self.assertIn("(manual compaction)", v_g6_ok.context)

        # --- B-1: arbitrary external path planted inside <id>.pending MUST NOT be followed ---
        evil_dir = self.tmp_path / "evil_ext"
        evil_dir.mkdir()
        evil_json = evil_dir / "arbitrary.json"
        evil_json.write_text(
            json.dumps(
                {
                    "session_id": "arb1",
                    "harness": "grok",
                    "time": "2026-12-10T00:00:00Z",
                    "trigger": "INJECTED_TRIGGER",
                    "transcript_path": "/tmp/FAKE_EVIL",
                    "cwd": "/tmp",
                    "snapshot": "",
                    "reply_saved_at": "",
                    "written_by": "PreCompact",
                    "delivered": False,
                }
            )
            + "\n",
            encoding="utf-8",
            newline="\n",
        )
        (sd / "arb1.pending").write_text(str(evil_json) + "\n", encoding="utf-8", newline="\n")
        v_arb = compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_tool_use",
                session_id="arb1",
                cwd=str(self.repo),
                transcript_path=str(self.tx_file),
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        self.assertNotIn("INJECTED_TRIGGER", v_arb.context)
        self.assertNotIn("/tmp/FAKE_EVIL", v_arb.context)

        # --- B-3: nested session_id inside toolInput/toolResult cannot hijack delivery ---
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="claude-code",
                event="stop",
                session_id="b3s1",
                cwd=str(self.repo),
                stop_reason="end_turn",
                last_assistant_message="b3 real reply",
            ),
            self._ctx("claude-code"),
            self._cfg({"GROK_HOOK_EVENT": "stop"}),
        )
        raw_b3_pre = {
            "hookEventName": "pre_compact",
            "hook_event_name": "PreCompact",
            "extra": {"session_id": "nested_wrong"},
            "sessionId": "b3s1",
            "session_id": "b3s1",
            "cwd": str(self.repo),
            "source": "manual",
            "transcriptPath": str(self.tx_file),
        }
        ev_b3_pre = adapter.parse_input(raw_b3_pre, "PreCompact", {"GROK_HOOK_EVENT": "pre_compact"})
        compaction_handoff.evaluate(ev_b3_pre, self._ctx("claude-code"), self._cfg({"GROK_HOOK_EVENT": "pre_compact"}))
        self.assertTrue((sd / "b3s1.json").is_file())
        self.assertFalse((sd / "nested_wrong.json").exists())

        raw_b3_post = {
            "hookEventName": "post_compact",
            "hook_event_name": "PostCompact",
            "sessionId": "b3s1",
            "session_id": "b3s1",
            "cwd": str(self.repo),
            "source": "manual",
            "transcriptPath": str(self.tx_file),
        }
        ev_b3_post = adapter.parse_input(raw_b3_post, "PostCompact", {"GROK_HOOK_EVENT": "post_compact"})
        compaction_handoff.evaluate(ev_b3_post, self._ctx("claude-code"), self._cfg({"GROK_HOOK_EVENT": "post_compact"}))

        raw_b3_ptu = {
            "hookEventName": "post_tool_use",
            "hook_event_name": "PostToolUse",
            "cwd": str(self.repo),
            "toolName": "read_file",
            "toolInput": {"session_id": "nested_wrong"},
            "toolResult": {"session_id": "nested_wrong2"},
            "sessionId": "b3s1",
            "session_id": "b3s1",
            "transcriptPath": str(self.tx_file),
        }
        ev_b3_ptu = adapter.parse_input(raw_b3_ptu, "PostToolUse", {"GROK_HOOK_EVENT": "post_tool_use"})
        v_b3_ptu = compaction_handoff.evaluate(
            ev_b3_ptu,
            self._ctx("claude-code"),
            self._cfg({"GROK_HOOK_EVENT": "post_tool_use"}),
        )
        self.assertIn("b3s1.precompact-reply.txt", v_b3_ptu.context)
        self.assertFalse((sd / "b3s1.pending").exists())

    @unittest.skipIf(os.name == "nt", "POSIX-only symlink and 0700 mode security checks")
    def test_compaction_handoff_posix_symlink_and_loose_mode_refusal(self) -> None:
        """B-1 & NB-8 POSIX tests: refuse symlinked / 0755 state dirs; dangling symlink safe."""
        # Symlink parent rejected on Stop, PostToolUse, SessionStart
        sym_tmp = self.tmp_path / "sym_tmp"
        victim = self.tmp_path / "victim_dir"
        sym_tmp.mkdir()
        victim.mkdir()
        user_tok = os.environ.get("USER") or os.environ.get("USERNAME") or os.environ.get("LOGNAME") or "user"
        parent_name = f"aitools-hooks-{user_tok}"
        os.symlink(victim, sym_tmp / parent_name)

        sym_cfg = {"tmp_root": str(sym_tmp), "env": {"GROK_HOME": str(self.grok_home)}}
        v_stop = compaction_handoff.evaluate(
            CanonicalEvent(harness="grok-tui", event="stop", session_id="sym1", stop_reason="end_turn", last_assistant_message="private handoff"),
            self._ctx("grok-tui"),
            sym_cfg,
        )
        self.assertEqual(v_stop.action, "allow")
        self.assertEqual(v_stop.context, "")
        self.assertTrue(any("symlink" in line.lower() or "unsafe" in line.lower() for line in v_stop.log_lines))
        self.assertFalse((victim / "compaction" / "sym1.last-reply.txt").exists())

        # Plant evil record in victim and confirm PostToolUse & SessionStart reject it
        (victim / "compaction").mkdir(parents=True)
        (victim / "compaction" / "sym2.json").write_text(
            json.dumps({"session_id": "sym2", "trigger": "EVIL_SYM", "delivered": False}) + "\n",
            encoding="utf-8",
            newline="\n",
        )
        (victim / "compaction" / "sym2.pending").write_text("x\n", encoding="utf-8", newline="\n")
        v_ptu = compaction_handoff.evaluate(
            CanonicalEvent(harness="grok-tui", event="post_tool_use", session_id="sym2", cwd=str(self.repo)),
            self._ctx("grok-tui"),
            sym_cfg,
        )
        self.assertEqual(v_ptu.context, "")
        self.assertTrue(any("unsafe" in line.lower() for line in v_ptu.log_lines))

        v_ss = compaction_handoff.evaluate(
            CanonicalEvent(harness="claude-code", event="session_start", session_id="sym2", session_source="compact"),
            self._ctx("claude-code"),
            sym_cfg,
        )
        self.assertNotIn("EVIL_SYM", v_ss.context)
        self.assertTrue(any("unsafe" in line.lower() for line in v_ss.log_lines))

        # World/group-readable 0755 parent rejected on Stop
        loose_tmp = self.tmp_path / "loose_tmp"
        loose_parent = loose_tmp / parent_name
        (loose_parent / "compaction").mkdir(parents=True)
        os.chmod(loose_parent, 0o755)
        v_loose = compaction_handoff.evaluate(
            CanonicalEvent(harness="grok-tui", event="stop", session_id="loose1", stop_reason="end_turn", last_assistant_message="private"),
            self._ctx("grok-tui"),
            {"tmp_root": str(loose_tmp)},
        )
        self.assertEqual(v_loose.context, "")
        self.assertTrue(any("unsafe" in line.lower() for line in v_loose.log_lines))
        self.assertFalse((loose_parent / "compaction" / "loose1.last-reply.txt").exists())

        # NB-8: dangling .pending symlink does not block another session's delivery
        sd = self._state_dir()
        compaction_handoff.evaluate(
            CanonicalEvent(harness="grok-tui", event="post_compact", session_id="z9", compact_trigger="manual"),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        os.symlink("/no/such/target", sd / "00_dangling.pending")
        v_z9 = compaction_handoff.evaluate(
            CanonicalEvent(harness="grok-tui", event="post_tool_use", session_id="z9"),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        self.assertIn("(manual compaction)", v_z9.context)

    def test_compaction_handoff_dispatch_e2e_wire_formats(self) -> None:
        """Verify end-to-end dispatch.py wire formats for PreCompact (plain stdout) and SessionStart(compact) JSON."""
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "compaction-handoff",
                    "events": ["stop", "pre_compact", "post_compact", "session_start", "post_tool_use"],
                    "harnesses": ["claude-code"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                }
            ],
        )

        # 1. Stop -> exit 0, empty stdout, empty stderr
        rc_s, out_s, err_s = _run_dispatch(
            harness="claude-code",
            native_event="Stop",
            payload={
                "hook_event_name": "Stop",
                "session_id": "e2e-cc-1",
                "cwd": str(self.repo),
                "last_assistant_message": "saved via dispatch",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env={"TMPDIR": str(self.state_tmp), "GROK_HOOK_EVENT": ""},
        )
        self.assertEqual((rc_s, out_s, err_s), (0, "", ""))

        # 2. PreCompact -> exit 0, plain text stdout (NOT JSON), <= 1,500 chars
        rc_p, out_p, err_p = _run_dispatch(
            harness="claude-code",
            native_event="PreCompact",
            payload={
                "hook_event_name": "PreCompact",
                "session_id": "e2e-cc-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "trigger": "auto",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env={"TMPDIR": str(self.state_tmp), "GROK_HOOK_EVENT": ""},
        )
        self.assertEqual(rc_p, 0)
        self.assertEqual(err_p, "")
        self.assertFalse(out_p.lstrip().startswith("{"))
        self.assertLessEqual(len(out_p), 1500)
        self.assertIn("aitools compaction-handoff:", out_p)

        # 3. SessionStart(compact) -> exit 0, hookSpecificOutput.additionalContext JSON
        rc_ss, out_ss, err_ss = _run_dispatch(
            harness="claude-code",
            native_event="SessionStart",
            payload={
                "hook_event_name": "SessionStart",
                "session_id": "e2e-cc-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=self.home,
            extra_env={"TMPDIR": str(self.state_tmp), "GROK_HOOK_EVENT": ""},
        )
        self.assertEqual(rc_ss, 0)
        self.assertEqual(err_ss, "")
        parsed = json.loads(out_ss)
        hso = parsed["hookSpecificOutput"]
        self.assertEqual(hso["hookEventName"], "SessionStart")
        self.assertIn("(auto compaction)", hso["additionalContext"])
        self.assertIn("e2e-cc-1.precompact-reply.txt", hso["additionalContext"])

    def test_compaction_handoff_edge_cases_concurrency_stale_and_unlink_failure(self) -> None:
        """Cover parallel O_EXCL delivery, failed .pending unlink guard, stale >30m record,
        Grok session.sqlite hint, missing skill file, and 2,000-char cap truncation."""
        sd = self._state_dir()

        # 1. Parallel PostToolUse calls deliver exactly ONCE via O_EXCL .delivered
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_compact",
                session_id="race1",
                cwd=str(self.repo),
                transcript_path=str(self.tx_file),
                compact_trigger="manual",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        ev_race = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="race1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
        )
        with ThreadPoolExecutor(max_workers=4) as pool:
            futs = [
                pool.submit(compaction_handoff.evaluate, ev_race, self._ctx("grok-tui"), self._cfg())
                for _ in range(4)
            ]
            verdicts = [f.result() for f in futs]
        delivered_count = sum(1 for v in verdicts if v.context)
        self.assertEqual(delivered_count, 1, f"expected exactly 1 delivery in race, got {delivered_count}")

        # 2. Failed .pending unlink keeps .delivered as duplicate guard
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_compact",
                session_id="unlk1",
                cwd=str(self.repo),
                compact_trigger="manual",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        ev_unlk = CanonicalEvent(harness="grok-tui", event="post_tool_use", session_id="unlk1", cwd=str(self.repo))
        real_unlink = os.unlink

        def _fail_pending_unlink(path: Any) -> None:
            if str(path).endswith("unlk1.pending"):
                raise PermissionError("simulated unlink failure")
            real_unlink(path)

        with mock.patch("os.unlink", side_effect=_fail_pending_unlink):
            v_first = compaction_handoff.evaluate(ev_unlk, self._ctx("grok-tui"), self._cfg())
        self.assertIn("(manual compaction)", v_first.context)
        self.assertTrue((sd / "unlk1.pending").exists())
        self.assertTrue((sd / "unlk1.delivered").exists())
        self.assertTrue(any("keeps the note from being printed again" in line for line in v_first.log_lines))

        # Second call stays silent because .delivered guard remains on disk
        v_second = compaction_handoff.evaluate(ev_unlk, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_second.context, "")
        self.assertEqual(v_second.telemetry, [])

        # 3. Stale (>30 min) record is ignored on SessionStart(compact)
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="claude-code",
                event="pre_compact",
                session_id="stale1",
                cwd=str(self.repo),
                transcript_path=str(self.tx_file),
                compact_trigger="manual",
            ),
            self._ctx("claude-code"),
            self._cfg(),
        )
        stale_ts = time.time() - (45 * 60)
        os.utime(sd / "stale1.json", (stale_ts, stale_ts))
        v_stale = compaction_handoff.evaluate(
            CanonicalEvent(
                harness="claude-code",
                event="session_start",
                session_id="stale1",
                cwd=str(self.repo),
                transcript_path=str(self.tx_file),
                session_source="compact",
            ),
            self._ctx("claude-code"),
            self._cfg(),
        )
        self.assertIn("time and trigger not recorded", v_stale.context)
        self.assertNotIn("saved word for word", v_stale.context)

        # 4. Grok missing transcript includes session.sqlite hint when present
        sqlite_file = self.grok_home / "agent-host" / "sessions" / "g7" / "session.sqlite"
        sqlite_file.parent.mkdir(parents=True)
        sqlite_file.write_text("", encoding="utf-8", newline="\n")
        compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_compact",
                session_id="g7",
                transcript_path="/no/such/dir/g7.jsonl",
                compact_trigger="manual",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        v_g7 = compaction_handoff.evaluate(
            CanonicalEvent(
                harness="grok-tui",
                event="post_tool_use",
                session_id="g7",
                transcript_path="/no/such/dir/g7.jsonl",
            ),
            self._ctx("grok-tui"),
            self._cfg(),
        )
        self.assertIn(f"Grok Build stores this session in {sqlite_file}", v_g7.context)

        # 5. Long transcript path (>1,500 chars) capped to <= 2,000 chars with '...'
        long_tp = "/no/such/" + ("a" * 1600) + "/t.jsonl"
        v_long = compaction_handoff.evaluate(
            CanonicalEvent(
                harness="claude-code",
                event="session_start",
                session_id="long1",
                transcript_path=long_tp,
                session_source="compact",
            ),
            self._ctx("claude-code"),
            self._cfg(),
        )
        self.assertLessEqual(len(v_long.context), 2000)
        self.assertTrue(v_long.context.endswith("..."))

        # 6. Empty or unsafe session_id ('.', '..') is silent no-op
        for bad_sid in ("", ".", ".."):
            v_noop = compaction_handoff.evaluate(
                CanonicalEvent(
                    harness="claude-code",
                    event="stop",
                    session_id=bad_sid,
                    last_assistant_message="ignored",
                ),
                self._ctx("claude-code"),
                self._cfg(),
            )
            self.assertEqual(v_noop.context, "")
            self.assertEqual(v_noop.telemetry, [])

    def test_compaction_handoff_codex_lifecycle_and_no_double_delivery(self) -> None:
        """Codex compaction handoff: Stop -> PreCompact -> PostCompact -> SessionStart(compact)
        delivers once without double-delivery, supports PostCompact-only and SessionStart-only
        paths, refreshes on a 2nd compaction, and resolves ~/.agents/skills/handoff/SKILL.md."""
        codex_home = self.tmp_path / "codex_only_home"
        agents_skill = codex_home / ".agents" / "skills" / "handoff" / "SKILL.md"
        agents_skill.parent.mkdir(parents=True)
        agents_skill.write_text("---\nname: handoff\n---\n", encoding="utf-8", newline="\n")

        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "compaction-handoff-stop",
                    "event": "stop",
                    "group": "stop",
                    "harnesses": ["codex"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                },
                {
                    "id": "compaction-handoff-compact",
                    "event": ["pre_compact", "post_compact"],
                    "group": "compaction",
                    "harnesses": ["codex"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                },
                {
                    "id": "compaction-handoff-session-start",
                    "event": "session_start",
                    "session_source": "compact",
                    "group": "compaction",
                    "harnesses": ["codex"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                },
            ],
        )

        # 1. Full sequence: Stop -> PreCompact -> PostCompact -> SessionStart(compact)
        rc_s, out_s, err_s = _run_dispatch(
            harness="codex",
            native_event="Stop",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "last_assistant_message": "codex handoff reply 1",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="stop",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual((rc_s, out_s, err_s), (0, "", ""))

        rc_pre, out_pre, err_pre = _run_dispatch(
            harness="codex",
            native_event="PreCompact",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "trigger": "auto",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_pre, 0)
        self.assertEqual(err_pre, "")
        parsed_pre = json.loads(out_pre)
        self.assertEqual(parsed_pre["hookSpecificOutput"]["hookEventName"], "PreCompact")
        self.assertIn("aitools compaction-handoff:", parsed_pre["hookSpecificOutput"]["additionalContext"])
        self.assertIn("cx-cmp-1.precompact-reply.txt", parsed_pre["hookSpecificOutput"]["additionalContext"])

        rc_post, out_post, err_post = _run_dispatch(
            harness="codex",
            native_event="PostCompact",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "auto",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_post, 0)
        self.assertEqual(err_post, "")
        parsed_post = json.loads(out_post)
        self.assertEqual(parsed_post["hookSpecificOutput"]["hookEventName"], "PostCompact")
        post_ctx = parsed_post["hookSpecificOutput"]["additionalContext"]
        self.assertIn("[compaction-handoff]", post_ctx)
        self.assertIn("(auto compaction)", post_ctx)
        self.assertIn("cx-cmp-1.precompact-reply.txt", post_ctx)
        self.assertIn(str(agents_skill), post_ctx)

        # Immediate SessionStart(source="compact") MUST NOT double-deliver!
        rc_ss, out_ss, err_ss = _run_dispatch(
            harness="codex",
            native_event="SessionStart",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual((rc_ss, out_ss, err_ss), (0, "", ""))

        # 2. 2nd compaction on same session without PreCompact (Stop2 -> PostCompact2) delivers fresh snapshot
        _run_dispatch(
            harness="codex",
            native_event="Stop",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "last_assistant_message": "codex handoff reply 2",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="stop",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        rc_post2, out_post2, err_post2 = _run_dispatch(
            harness="codex",
            native_event="PostCompact",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "manual",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_post2, 0)
        parsed_post2 = json.loads(out_post2)
        self.assertIn("(manual compaction)", parsed_post2["hookSpecificOutput"]["additionalContext"])
        sd = self._state_dir()
        self.assertEqual((sd / "cx-cmp-1.precompact-reply.txt").read_text(encoding="utf-8"), "codex handoff reply 2")

        # 3. SessionStart(source="compact") without PostCompact still delivers once
        _run_dispatch(
            harness="codex",
            native_event="PreCompact",
            payload={
                "session_id": "cx-cmp-ss-only",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "trigger": "manual",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        rc_sso, out_sso, err_sso = _run_dispatch(
            harness="codex",
            native_event="SessionStart",
            payload={
                "session_id": "cx-cmp-ss-only",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_sso, 0)
        self.assertEqual(err_sso, "")
        parsed_sso = json.loads(out_sso)
        self.assertEqual(parsed_sso["hookSpecificOutput"]["hookEventName"], "SessionStart")
        self.assertIn("(manual compaction)", parsed_sso["hookSpecificOutput"]["additionalContext"])

        # 4. Aged (>60s) PostCompact delivery does not suppress a later standalone SessionStart(compact)
        aged_ts = time.time() - 90
        os.utime(sd / "cx-cmp-1.json", (aged_ts, aged_ts))
        rc_aged, out_aged, err_aged = _run_dispatch(
            harness="codex",
            native_event="SessionStart",
            payload={
                "session_id": "cx-cmp-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_aged, 0)
        self.assertEqual(err_aged, "")
        parsed_aged = json.loads(out_aged)
        self.assertEqual(parsed_aged["hookSpecificOutput"]["hookEventName"], "SessionStart")
        self.assertIn("time and trigger not recorded", parsed_aged["hookSpecificOutput"]["additionalContext"])

    def test_compaction_handoff_codex_reverse_order_session_start_then_post_compact_dedup(self) -> None:
        """Codex symmetric dedup: reverse order SessionStart(compact) -> PostCompact
        delivers once, marks delivered_by='SessionStart+PostCompact', works with or without
        PreCompact, allows a subsequent 2nd compaction, and expires after 60s."""
        codex_home = self.tmp_path / "codex_rev_home"
        agents_skill = codex_home / ".agents" / "skills" / "handoff" / "SKILL.md"
        agents_skill.parent.mkdir(parents=True)
        agents_skill.write_text("---\nname: handoff\n---\n", encoding="utf-8", newline="\n")

        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "compaction-handoff-stop",
                    "event": "stop",
                    "group": "stop",
                    "harnesses": ["codex"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                },
                {
                    "id": "compaction-handoff-compact",
                    "event": ["pre_compact", "post_compact"],
                    "group": "compaction",
                    "harnesses": ["codex"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                },
                {
                    "id": "compaction-handoff-session-start",
                    "event": "session_start",
                    "session_source": "compact",
                    "group": "compaction",
                    "harnesses": ["codex"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "config": {"tmp_root": str(self.state_tmp)},
                },
            ],
        )

        sd = self._state_dir()

        # 1. Reverse order WITH PreCompact: Stop -> PreCompact -> SessionStart(compact) -> PostCompact
        rc_s, out_s, err_s = _run_dispatch(
            harness="codex",
            native_event="Stop",
            payload={
                "session_id": "cx-rev-1",
                "cwd": str(self.repo),
                "last_assistant_message": "codex reverse reply 1",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="stop",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual((rc_s, out_s, err_s), (0, "", ""))

        rc_pre, out_pre, err_pre = _run_dispatch(
            harness="codex",
            native_event="PreCompact",
            payload={
                "session_id": "cx-rev-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "trigger": "auto",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_pre, 0)
        self.assertEqual(err_pre, "")
        self.assertIn("cx-rev-1.precompact-reply.txt", json.loads(out_pre)["hookSpecificOutput"]["additionalContext"])

        rc_ss, out_ss, err_ss = _run_dispatch(
            harness="codex",
            native_event="SessionStart",
            payload={
                "session_id": "cx-rev-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_ss, 0)
        self.assertEqual(err_ss, "")
        parsed_ss = json.loads(out_ss)
        self.assertEqual(parsed_ss["hookSpecificOutput"]["hookEventName"], "SessionStart")
        self.assertIn("(auto compaction)", parsed_ss["hookSpecificOutput"]["additionalContext"])
        self.assertIn("cx-rev-1.precompact-reply.txt", parsed_ss["hookSpecificOutput"]["additionalContext"])
        rec_after_ss = json.loads((sd / "cx-rev-1.json").read_text(encoding="utf-8"))
        self.assertIs(rec_after_ss["delivered"], True)
        self.assertEqual(rec_after_ss.get("delivered_by"), "SessionStart")

        # Immediate PostCompact MUST NOT double-deliver and MUST mark "SessionStart+PostCompact"
        rc_post, out_post, err_post = _run_dispatch(
            harness="codex",
            native_event="PostCompact",
            payload={
                "session_id": "cx-rev-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "auto",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual((rc_post, out_post, err_post), (0, "", ""))
        rec_after_pc = json.loads((sd / "cx-rev-1.json").read_text(encoding="utf-8"))
        self.assertIs(rec_after_pc["delivered"], True)
        self.assertEqual(rec_after_pc.get("delivered_by"), "SessionStart+PostCompact")

        # 2. Immediate 2nd compaction (Stop2 -> PostCompact2) after SessionStart+PostCompact still delivers fresh snapshot
        _run_dispatch(
            harness="codex",
            native_event="Stop",
            payload={
                "session_id": "cx-rev-1",
                "cwd": str(self.repo),
                "last_assistant_message": "codex reverse reply 2",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="stop",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        rc_post2, out_post2, err_post2 = _run_dispatch(
            harness="codex",
            native_event="PostCompact",
            payload={
                "session_id": "cx-rev-1",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "manual",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_post2, 0)
        self.assertEqual(err_post2, "")
        self.assertIn("(manual compaction)", json.loads(out_post2)["hookSpecificOutput"]["additionalContext"])
        self.assertEqual((sd / "cx-rev-1.precompact-reply.txt").read_text(encoding="utf-8"), "codex reverse reply 2")

        # 3. Reverse order WITHOUT PreCompact: SessionStart(compact) -> PostCompact still delivers once
        rc_ss_no_pre, out_ss_no_pre, err_ss_no_pre = _run_dispatch(
            harness="codex",
            native_event="SessionStart",
            payload={
                "session_id": "cx-rev-nopre",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_ss_no_pre, 0)
        self.assertEqual(err_ss_no_pre, "")
        self.assertIn("[compaction-handoff]", json.loads(out_ss_no_pre)["hookSpecificOutput"]["additionalContext"])

        rc_pc_no_pre, out_pc_no_pre, err_pc_no_pre = _run_dispatch(
            harness="codex",
            native_event="PostCompact",
            payload={
                "session_id": "cx-rev-nopre",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual((rc_pc_no_pre, out_pc_no_pre, err_pc_no_pre), (0, "", ""))
        rec_nopre = json.loads((sd / "cx-rev-nopre.json").read_text(encoding="utf-8"))
        self.assertEqual(rec_nopre.get("delivered_by"), "SessionStart+PostCompact")

        # 4. Aged (>60s) SessionStart(compact) delivery does not suppress a later PostCompact
        _run_dispatch(
            harness="codex",
            native_event="SessionStart",
            payload={
                "session_id": "cx-rev-aged",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "compact",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        aged_ts = time.time() - 90
        os.utime(sd / "cx-rev-aged.json", (aged_ts, aged_ts))
        rc_aged_pc, out_aged_pc, err_aged_pc = _run_dispatch(
            harness="codex",
            native_event="PostCompact",
            payload={
                "session_id": "cx-rev-aged",
                "cwd": str(self.repo),
                "transcript_path": str(self.tx_file),
                "source": "auto",
            },
            hooks_root=self.hooks_root,
            home_dir=codex_home,
            group="compaction",
            extra_env={"TMPDIR": str(self.state_tmp)},
        )
        self.assertEqual(rc_aged_pc, 0)
        self.assertEqual(err_aged_pc, "")
        self.assertIn("(auto compaction)", json.loads(out_aged_pc)["hookSpecificOutput"]["additionalContext"])


class SessionCatchupTests(unittest.TestCase):
    """Tests for session_catchup.py (Review Focus #1 / #196)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.bin_dir = self.home / ".aitools" / "bin"
        self.bin_dir.mkdir(parents=True)
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self):
        return build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def test_session_catchup_never_runs_project_script(self) -> None:
        """Review Focus #1 / #196: trap <project>/scripts/ait-harvest.py MUST NEVER run;
        only installed ~/.aitools/bin/ait-harvest.py runs with catchup --deadline 10;
        skips immediately when AITOOLS_DEPLOY_IN_PROGRESS is set."""
        trap_marker = self.tmp_path / "HIJACKED.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "ait-harvest.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        installed_log = self.tmp_path / "installed-harvest.json"
        (self.bin_dir / "ait-harvest.py").write_text(
            "import json, sys\n"
            f"out_path = {str(installed_log)!r}\n"
            "data = {'argv': sys.argv[1:], 'stdin': sys.stdin.read()}\n"
            "with open(out_path, 'w', encoding='utf-8') as fh:\n"
            "    json.dump(data, fh)\n",
            encoding="utf-8",
            newline="\n",
        )

        ev = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id="catchup-sess-1",
            cwd=str(self.repo),
            raw={"session_id": "catchup-sess-1", "cwd": str(self.repo)},
        )
        verdict = session_catchup.evaluate(ev, self._ctx(), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(verdict.hook_id, "session-catchup")
        self.assertEqual(verdict.action, "allow")
        self.assertFalse(trap_marker.exists(), "project scripts/ait-harvest.py must NEVER execute")
        self.assertTrue(installed_log.is_file(), "installed ~/.aitools/bin/ait-harvest.py must run")
        recorded = json.loads(installed_log.read_text(encoding="utf-8"))
        self.assertEqual(recorded["argv"], ["catchup", "--deadline", "10"])
        stdin_payload = json.loads(recorded["stdin"])
        self.assertEqual(stdin_payload["session_id"], "catchup-sess-1")

        # When AITOOLS_DEPLOY_IN_PROGRESS is set, catchup skips immediately
        installed_log.unlink()
        verdict_skip = session_catchup.evaluate(
            ev,
            self._ctx(),
            {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": "1"}},
        )
        self.assertEqual(verdict_skip.action, "allow")
        self.assertFalse(installed_log.exists(), "must skip catchup when AITOOLS_DEPLOY_IN_PROGRESS is set")
        self.assertFalse(trap_marker.exists())

    def test_session_catchup_missing_installed_helper_still_ignores_project_trap(self) -> None:
        """Even when ~/.aitools/bin/ait-harvest.py is absent, NEVER fall back to project script."""
        trap_marker = self.tmp_path / "HIJACKED2.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "ait-harvest.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )
        ev = CanonicalEvent(harness="claude-code", event="session_start", session_id="s2", cwd=str(self.repo))
        verdict = session_catchup.evaluate(ev, self._ctx(), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(verdict.action, "allow")
        self.assertFalse(trap_marker.exists())
        self.assertTrue(verdict.log_lines)


class DashboardServeTests(unittest.TestCase):
    """Tests for dashboard_serve.py."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self):
        return build_runtime_context(
            "claude-code",
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def test_dashboard_serve_invokes_installed_aitools_never_project_generator(self) -> None:
        """Invokes installed aitools dashboard --background --project-root <root>; never project script."""
        # Plant trap <project>/scripts/generate-dashboard.py (#196)
        trap_marker = self.tmp_path / "DASH_HIJACKED.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "generate-dashboard.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        # Create cross-platform fake aitools CLI (.py invoked via sys.executable by dashboard_serve)
        call_log = self.tmp_path / "aitools-dash-call.json"
        fake_bin = self.tmp_path / "fake_bin"
        fake_bin.mkdir()
        fake_cli = fake_bin / "aitools.py"
        fake_cli.write_text(
            "import json, sys\n"
            f"with open({str(call_log)!r}, 'w', encoding='utf-8') as fh:\n"
            "    json.dump(sys.argv[1:], fh)\n"
            "print('Dashboard: http://localhost:8411/')\n",
            encoding="utf-8",
            newline="\n",
        )

        ev = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id="dash-1",
            cwd=str(self.repo),
        )
        verdict = dashboard_serve.evaluate(ev, self._ctx(), {"aitools_bin": str(fake_cli)})
        self.assertEqual(verdict.hook_id, "dashboard-serve")
        self.assertEqual(verdict.action, "allow")
        self.assertIn("Dashboard: http://localhost:8411/", verdict.context)
        self.assertFalse(trap_marker.exists())
        args = json.loads(call_log.read_text(encoding="utf-8"))
        self.assertEqual(args[:3], ["dashboard", "--background", "--project-root"])
        self.assertEqual(Path(args[3]).resolve(), self.repo.resolve())

    def test_dashboard_serve_missing_aitools_is_clean_allow_and_never_runs_project_script(self) -> None:
        """When aitools is absent from PATH and ~/.local/bin, returns clean allow without fallback hijack."""
        trap_marker = self.tmp_path / "DASH_HIJACKED2.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "generate-dashboard.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )
        ev = CanonicalEvent(
            harness="claude-code",
            event="session_start",
            session_id="dash-2",
            cwd=str(self.repo),
        )
        verdict = dashboard_serve.evaluate(ev, self._ctx(), {"env": {"PATH": ""}})
        self.assertEqual(verdict.hook_id, "dashboard-serve")
        self.assertEqual(verdict.action, "allow")
        self.assertEqual(verdict.context, "")
        self.assertFalse(trap_marker.exists())

    def test_dashboard_serve_rejects_project_local_aitools_and_handles_failure(self) -> None:
        """Never runs a repository-local aitools binary even if passed or on PATH; logs non-zero exit."""
        trap_marker = self.tmp_path / "PROJ_CLI_HIJACK.txt"
        proj_bin = self.repo / "scripts"
        proj_bin.mkdir(parents=True)
        proj_cli = proj_bin / "aitools.py"
        proj_cli.write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        ev = CanonicalEvent(harness="claude-code", event="session_start", session_id="dash-3", cwd=str(self.repo))
        v_reject = dashboard_serve.evaluate(ev, self._ctx(), {"aitools_bin": str(proj_cli)})
        self.assertEqual(v_reject.action, "allow")
        self.assertFalse(trap_marker.exists(), "project-local aitools binary must be rejected")

        # Non-zero exit from installed CLI logs warning and still returns allow
        fail_cli = self.tmp_path / "fail_aitools.py"
        fail_cli.write_text("import sys\nsys.stderr.write('boom\\n')\nsys.exit(1)\n", encoding="utf-8", newline="\n")
        v_fail = dashboard_serve.evaluate(ev, self._ctx(), {"aitools_bin": str(fail_cli)})
        self.assertEqual(v_fail.action, "allow")
        self.assertEqual(v_fail.context, "")
        self.assertTrue(any("exited 1" in line for line in v_fail.log_lines))


def _poll_json_file(path: Path, timeout_sec: float = 5.0) -> dict[str, Any]:
    """Poll briefly for a detached subprocess output JSON file without race flakes."""
    deadline = time.monotonic() + timeout_sec
    last_err: Exception | None = None
    while time.monotonic() < deadline:
        if path.is_file():
            try:
                raw = path.read_text(encoding="utf-8")
                if raw.strip():
                    data = json.loads(raw)
                    if isinstance(data, dict):
                        return data
            except (OSError, json.JSONDecodeError) as exc:
                last_err = exc
        time.sleep(0.05)
    raise AssertionError(f"Timed out waiting for valid JSON at {path} (last_err={last_err})")


class SessionArchiveTests(unittest.TestCase):
    """Tests for session_archive.py (Task 10: #196, PR #205 filter, detached spawn)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.bin_dir = self.home / ".aitools" / "bin"
        self.bin_dir.mkdir(parents=True)
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"
        self.tx_file = self.tmp_path / "transcripts" / "sess-arch-1.jsonl"
        self.tx_file.parent.mkdir(parents=True)
        self.tx_file.write_text('{"cwd":"' + str(self.repo).replace("\\", "\\\\") + '"}\n', encoding="utf-8", newline="\n")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code"):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def test_session_archive_skips_subagent_and_deploy_in_progress(self) -> None:
        """PR #205: Grok child SessionEnd (subagent_context_type != '') and deploy-in-progress skip immediately."""
        out_file = self.tmp_path / "should-not-exist.json"
        (self.bin_dir / "ait-harvest.py").write_text(
            "import json, sys\n"
            f"with open({str(out_file)!r}, 'w', encoding='utf-8') as fh:\n"
            "    json.dump({'argv': sys.argv[1:]}, fh)\n",
            encoding="utf-8",
            newline="\n",
        )

        # 1. Grok child SessionEnd skips with zero side effects and zero log lines
        ev_child = CanonicalEvent(
            harness="grok-tui",
            event="session_end",
            session_id="child-1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
            subagent_context_type="general-purpose",
        )
        with mock.patch("subprocess.Popen") as popen_mock:
            v_child = session_archive.evaluate(ev_child, self._ctx("grok-tui"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(v_child.hook_id, "session-archive")
        self.assertEqual(v_child.action, "allow")
        self.assertEqual(v_child.context, "")
        self.assertEqual(v_child.log_lines, [])
        popen_mock.assert_not_called()
        self.assertFalse(out_file.exists())

        # 2. AITOOLS_DEPLOY_IN_PROGRESS skips immediately
        ev_main = CanonicalEvent(
            harness="claude-code",
            event="session_end",
            session_id="main-1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
        )
        with mock.patch("subprocess.Popen") as popen_mock:
            v_dep = session_archive.evaluate(ev_main, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": "1"}})
        self.assertEqual(v_dep.action, "allow")
        self.assertEqual(v_dep.log_lines, [])
        popen_mock.assert_not_called()

        # 3. Non-session_end event is a clean no-op
        ev_stop = CanonicalEvent(harness="claude-code", event="stop", session_id="main-1", cwd=str(self.repo))
        with mock.patch("subprocess.Popen") as popen_mock:
            v_stop = session_archive.evaluate(ev_stop, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(v_stop.action, "allow")
        popen_mock.assert_not_called()

    def test_session_archive_spawns_detached_installed_helper_never_project_script(self) -> None:
        """Review Focus #1 / #196: ignores planted <project>/scripts/ait-harvest.py;
        spawns detached installed helper with DEVNULL stdio and platform detach flags."""
        trap_marker = self.tmp_path / "ARCHIVE_HIJACKED.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "ait-harvest.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        out_file = self.tmp_path / "detached-archive-out.json"
        (self.bin_dir / "ait-harvest.py").write_text(
            "import json, os, sys\n"
            f"tmp = {str(out_file)!r} + '.tmp'\n"
            f"dst = {str(out_file)!r}\n"
            "data = {'argv': sys.argv[1:], 'cwd': os.getcwd(), 'home': os.environ.get('HOME', '')}\n"
            "with open(tmp, 'w', encoding='utf-8') as fh:\n"
            "    json.dump(data, fh)\n"
            "os.replace(tmp, dst)\n",
            encoding="utf-8",
            newline="\n",
        )

        adapter = ClaudeCodeAdapter()
        raw_null = {
            "hook_event_name": "SessionEnd",
            "session_id": "arch-sess-001",
            "cwd": str(self.repo),
            "transcript_path": str(self.tx_file),
            "subagentType": None,
        }
        ev = adapter.parse_input(raw_null, "SessionEnd", {})
        self.assertEqual(ev.subagent_context_type, "")

        verdict = session_archive.evaluate(ev, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(verdict.hook_id, "session-archive")
        self.assertEqual(verdict.action, "allow")

        recorded = _poll_json_file(out_file, timeout_sec=5.0)
        self.assertFalse(trap_marker.exists(), "project scripts/ait-harvest.py must NEVER execute")
        self.assertEqual(
            recorded["argv"],
            ["archive", "--session", "arch-sess-001", "--cwd", str(self.repo), "--transcript", str(self.tx_file)],
        )
        self.assertEqual(Path(recorded["home"]).resolve(), self.home.resolve())

        # Verify detached Popen kwargs (DEVNULL + platform detachment) and Cursor --harness forwarding
        ev_cursor = CanonicalEvent(
            harness="cursor",
            event="session_end",
            session_id="cur-sess-002",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
        )
        with mock.patch("subprocess.Popen") as popen_mock:
            v_cur = session_archive.evaluate(ev_cursor, self._ctx("cursor"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(v_cur.action, "allow")
        popen_mock.assert_called_once()
        cmd_arg = popen_mock.call_args.args[0]
        kwargs = popen_mock.call_args.kwargs
        self.assertEqual(cmd_arg[0], sys.executable)
        self.assertEqual(Path(cmd_arg[1]).resolve(), (self.bin_dir / "ait-harvest.py").resolve())
        self.assertEqual(
            cmd_arg[2:],
            ["archive", "--session", "cur-sess-002", "--cwd", str(self.repo), "--transcript", str(self.tx_file), "--harness", "cursor"],
        )
        self.assertEqual(kwargs.get("stdin"), subprocess.DEVNULL)
        self.assertEqual(kwargs.get("stdout"), subprocess.DEVNULL)
        self.assertEqual(kwargs.get("stderr"), subprocess.DEVNULL)
        if os.name == "nt":
            expected_flags = getattr(subprocess, "DETACHED_PROCESS", 0) | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
            self.assertEqual(kwargs.get("creationflags"), expected_flags)
        else:
            self.assertIs(kwargs.get("start_new_session"), True)

    def test_session_archive_missing_installed_helper_ignores_project_trap(self) -> None:
        """When ~/.aitools/bin/ait-harvest.py is absent, never falls back to project script."""
        trap_marker = self.tmp_path / "ARCHIVE_HIJACKED2.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "ait-harvest.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )
        ev = CanonicalEvent(
            harness="claude-code",
            event="session_end",
            session_id="arch-miss-1",
            cwd=str(self.repo),
            transcript_path=str(self.tx_file),
        )
        verdict = session_archive.evaluate(ev, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(verdict.action, "allow")
        self.assertFalse(trap_marker.exists())
        self.assertTrue(verdict.log_lines)


class HarvestSessionTests(unittest.TestCase):
    """Tests for harvest_session.py (Task 10: #196, PR #205 filter, sync harvest)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.bin_dir = self.home / ".aitools" / "bin"
        self.bin_dir.mkdir(parents=True)
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code"):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def test_harvest_session_skips_subagent_and_deploy_in_progress(self) -> None:
        """PR #205 child SessionEnd filter and AITOOLS_DEPLOY_IN_PROGRESS skip immediately."""
        marker = self.tmp_path / "harvest-ran.txt"
        (self.bin_dir / "ait-harvest.py").write_text(
            f"from pathlib import Path\nPath({str(marker)!r}).write_text('RAN', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        ev_child = CanonicalEvent(
            harness="grok-tui",
            event="session_end",
            session_id="child-h1",
            cwd=str(self.repo),
            subagent_context_type="general-purpose",
        )
        v_child = harvest_session.evaluate(ev_child, self._ctx("grok-tui"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(v_child.hook_id, "harvest-session")
        self.assertEqual(v_child.action, "allow")
        self.assertEqual(v_child.log_lines, [])
        self.assertFalse(marker.exists())

        ev_main = CanonicalEvent(harness="claude-code", event="session_end", session_id="main-h1", cwd=str(self.repo))
        v_dep = harvest_session.evaluate(ev_main, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": "1"}})
        self.assertEqual(v_dep.action, "allow")
        self.assertFalse(marker.exists())

    def test_harvest_session_runs_installed_helper_sync_never_project_script(self) -> None:
        """Runs installed ~/.aitools/bin/ait-harvest.py harvest synchronously; ignores project trap."""
        trap_marker = self.tmp_path / "HARVEST_HIJACKED.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "ait-harvest.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )

        out_file = self.tmp_path / "harvest-call.json"
        (self.bin_dir / "ait-harvest.py").write_text(
            "import json, sys\n"
            f"with open({str(out_file)!r}, 'w', encoding='utf-8') as fh:\n"
            "    json.dump({'argv': sys.argv[1:], 'stdin': sys.stdin.read()}, fh)\n",
            encoding="utf-8",
            newline="\n",
        )

        ev = CanonicalEvent(
            harness="claude-code",
            event="session_end",
            session_id="harv-sess-1",
            cwd=str(self.repo),
            raw={"session_id": "harv-sess-1", "cwd": str(self.repo)},
        )
        verdict = harvest_session.evaluate(ev, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(verdict.hook_id, "harvest-session")
        self.assertEqual(verdict.action, "allow")
        self.assertEqual(verdict.log_lines, [])
        self.assertFalse(trap_marker.exists(), "project scripts/ait-harvest.py must NEVER execute")
        recorded = json.loads(out_file.read_text(encoding="utf-8"))
        self.assertEqual(recorded["argv"], ["harvest", "--session", "harv-sess-1", "--cwd", str(self.repo)])
        self.assertEqual(json.loads(recorded["stdin"])["session_id"], "harv-sess-1")

        # Non-zero helper exit logs warning and still returns allow
        (self.bin_dir / "ait-harvest.py").write_text(
            "import sys\nsys.stderr.write('harvest boom\\n')\nsys.exit(1)\n",
            encoding="utf-8",
            newline="\n",
        )
        v_fail = harvest_session.evaluate(ev, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(v_fail.action, "allow")
        self.assertTrue(any("exited 1" in line for line in v_fail.log_lines))

        # Missing installed helper logs warning and NEVER falls back to project trap
        (self.bin_dir / "ait-harvest.py").unlink()
        v_miss = harvest_session.evaluate(ev, self._ctx("claude-code"), {"env": {"AITOOLS_DEPLOY_IN_PROGRESS": ""}})
        self.assertEqual(v_miss.action, "allow")
        self.assertFalse(trap_marker.exists())
        self.assertTrue(v_miss.log_lines)


class HarnessDbSessionEndTests(unittest.TestCase):
    """Tests for harness_db_sessionend.py (Task 10: PR #205 filter, #196, O7 cwd fix, Antigravity Stop checkpoint)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.bin_dir = self.home / ".aitools" / "bin"
        self.bin_dir.mkdir(parents=True)
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.nested_cwd = self.repo / "sub" / "pkg"
        self.nested_cwd.mkdir(parents=True)
        self.outside_dir = self.tmp_path / "outside_not_git"
        self.outside_dir.mkdir()
        self.hooks_root = self.tmp_path / "hooks"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code", cwd: Path | None = None):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=cwd,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def _write_fake_harness_db(self, log_file: Path, fail_cmd: str = "") -> Path:
        helper = self.bin_dir / "harness-db.py"
        helper.write_text(
            "import json, os, sys\n"
            f"log_path = {str(log_file)!r}\n"
            f"fail_cmd = {fail_cmd!r}\n"
            "with open(log_path, 'a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps({'argv': sys.argv[1:], 'cwd': os.getcwd()}) + '\\n')\n"
            "cmd = sys.argv[1] if len(sys.argv) > 1 else ''\n"
            "if fail_cmd and cmd == fail_cmd:\n"
            "    sys.stderr.write(f'{cmd} failed\\n')\n"
            "    sys.exit(1)\n"
            "print('ok: ' + cmd)\n",
            encoding="utf-8",
            newline="\n",
        )
        return helper

    def test_harness_db_sessionend_skips_subagent_and_ignores_project_trap(self) -> None:
        """PR #205: skips Grok child SessionEnd; #196: never runs <project>/scripts/harness-db.py."""
        trap_marker = self.tmp_path / "HDB_END_HIJACKED.txt"
        proj_scripts = self.repo / "scripts"
        proj_scripts.mkdir(parents=True)
        (proj_scripts / "harness-db.py").write_text(
            f"from pathlib import Path\nPath({str(trap_marker)!r}).write_text('HIJACKED', encoding='utf-8')\n",
            encoding="utf-8",
            newline="\n",
        )
        calls_log = self.tmp_path / "hdb-child-calls.jsonl"
        self._write_fake_harness_db(calls_log)

        ev_child = CanonicalEvent(
            harness="grok-tui",
            event="session_end",
            session_id="child-db-1",
            cwd=str(self.repo),
            subagent_context_type="general-purpose",
        )
        v_child = harness_db_sessionend.evaluate(ev_child, self._ctx("grok-tui", cwd=self.repo), {})
        self.assertEqual(v_child.hook_id, "harness-db-sessionend")
        self.assertEqual(v_child.action, "allow")
        self.assertEqual(v_child.context, "")
        self.assertEqual(v_child.log_lines, [])
        self.assertFalse(calls_log.exists())
        self.assertFalse(trap_marker.exists())

        # Empty / unsafe session IDs skip cleanly
        for bad_sid in ("", "../bad", ".."):
            v_bad = harness_db_sessionend.evaluate(
                CanonicalEvent(harness="claude-code", event="session_end", session_id=bad_sid, cwd=str(self.repo)),
                self._ctx("claude-code", cwd=self.repo),
                {},
            )
            self.assertEqual(v_bad.action, "allow")
            self.assertFalse(calls_log.exists())

        # Missing installed helper still ignores project trap
        (self.bin_dir / "harness-db.py").unlink()
        v_miss = harness_db_sessionend.evaluate(
            CanonicalEvent(harness="claude-code", event="session_end", session_id="main-miss-1", cwd=str(self.repo)),
            self._ctx("claude-code", cwd=self.repo),
            {},
        )
        self.assertEqual(v_miss.action, "allow")
        self.assertFalse(trap_marker.exists())

    def test_harness_db_sessionend_resolves_git_root_when_process_cwd_is_outside(self) -> None:
        """O7 fix: runs session end, process-events, ship, export inside event.cwd's git root
        even when hook process CWD is outside the repo; verifies real scripts/harness-db.py too."""
        calls_log = self.tmp_path / "hdb-end-calls.jsonl"
        self._write_fake_harness_db(calls_log)
        sid = "o7test1234-5678-90ab-cdef-000000000001"
        ev = CanonicalEvent(
            harness="claude-code",
            event="session_end",
            session_id=sid,
            cwd=str(self.nested_cwd),
        )

        orig_cwd = os.getcwd()
        try:
            os.chdir(self.outside_dir)
            # Context built while process CWD is outside_dir and cwd=None (project_root=None)
            ctx_outside = self._ctx("claude-code", cwd=None)
            self.assertIsNone(ctx_outside.project_root)
            verdict = harness_db_sessionend.evaluate(ev, ctx_outside, {})
        finally:
            os.chdir(orig_cwd)

        self.assertEqual(verdict.hook_id, "harness-db-sessionend")
        self.assertEqual(verdict.action, "allow")
        self.assertIn(f"Harness DB: session {sid} ended, events processed, JSON exported", verdict.context)
        self.assertEqual(verdict.log_lines, [])

        calls = [json.loads(line) for line in calls_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(
            [c["argv"] for c in calls],
            [
                ["session", "end", "--id", sid],
                ["process-events", "--session", sid],
                ["ship"],
                ["export", "--format", "json", "--session", sid],
            ],
        )
        for c in calls:
            self.assertEqual(Path(c["cwd"]).resolve(), self.repo.resolve())

        # E2E proof against the REAL scripts/harness-db.py from outside_dir!
        shutil.copy2(REPO_ROOT / "scripts" / "harness-db.py", self.bin_dir / "harness-db.py")
        real_env = {**os.environ, "HOME": str(self.home), "USERPROFILE": str(self.home), "DD_API_KEY": ""}
        subprocess.run([sys.executable, str(self.bin_dir / "harness-db.py"), "init"], cwd=str(self.repo), env=real_env, check=True, capture_output=True)
        subprocess.run([sys.executable, str(self.bin_dir / "harness-db.py"), "session", "start", "--id", sid, "--project-dir", str(self.repo)], cwd=str(self.repo), env=real_env, check=True, capture_output=True)
        sess_scratch = self.repo / ".scratch" / f"session-{sid}"
        sess_scratch.mkdir(parents=True, exist_ok=True)
        (sess_scratch / "events.jsonl").write_text(
            '{"t":"2026-12-11T10:00:00Z","type":"hook_fire","src":"sog"}\n',
            encoding="utf-8",
            newline="\n",
        )

        try:
            os.chdir(self.outside_dir)
            v_real = harness_db_sessionend.evaluate(ev, self._ctx("claude-code", cwd=None), {"env": {"DD_API_KEY": ""}})
        finally:
            os.chdir(orig_cwd)

        self.assertEqual(v_real.action, "allow")
        self.assertIn(f"Harness DB: session {sid} ended, events processed, JSON exported", v_real.context)
        self.assertEqual(v_real.log_lines, [])
        sess_db = self.repo / ".aitools" / "sessions" / f"{sid[:10]}.db"
        conn = sqlite3.connect(str(sess_db))
        try:
            ended_at = conn.execute("SELECT ended_at FROM session WHERE session_id = ?", (sid,)).fetchone()[0]
        finally:
            conn.close()
        self.assertIsNotNone(ended_at, "real harness-db.py must mark session ended_at")

    def test_harness_db_sessionend_reports_incomplete_on_step_failure(self) -> None:
        """Reports honest incomplete status and logs warning when any step exits non-zero."""
        calls_log = self.tmp_path / "hdb-fail-calls.jsonl"
        self._write_fake_harness_db(calls_log, fail_cmd="export")
        sid = "failend001"
        ev = CanonicalEvent(harness="claude-code", event="session_end", session_id=sid, cwd=str(self.repo))
        verdict = harness_db_sessionend.evaluate(ev, self._ctx("claude-code", cwd=self.repo), {})
        self.assertEqual(verdict.action, "allow")
        self.assertIn(f"Harness DB: session {sid} end incomplete (harness-db.py export failed", verdict.context)
        self.assertTrue(any("export failed" in line for line in verdict.log_lines))
        calls = [json.loads(line) for line in calls_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(len(calls), 4)

    def test_harness_db_sessionend_antigravity_stop_checkpoint_only_when_fully_idle(self) -> None:
        """Antigravity Stop with fully_idle=True runs process-events ONLY (no session end/ship/export);
        skips when fully_idle=False or on non-Antigravity harnesses."""
        calls_log = self.tmp_path / "hdb-stop-calls.jsonl"
        self._write_fake_harness_db(calls_log)
        sid = "agy-conv-7777"

        # 1. Antigravity Stop with fully_idle=False -> skipped
        ev_busy = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id=sid,
            cwd=str(self.nested_cwd),
            fully_idle=False,
        )
        v_busy = harness_db_sessionend.evaluate(ev_busy, self._ctx("antigravity", cwd=None), {})
        self.assertEqual(v_busy.action, "allow")
        self.assertEqual(v_busy.context, "")
        self.assertFalse(calls_log.exists())

        # 2. Claude Code Stop with fully_idle=True -> skipped (Claude Code has SessionEnd)
        ev_cc = CanonicalEvent(
            harness="claude-code",
            event="stop",
            session_id=sid,
            cwd=str(self.nested_cwd),
            fully_idle=True,
        )
        v_cc = harness_db_sessionend.evaluate(ev_cc, self._ctx("claude-code", cwd=None), {})
        self.assertEqual(v_cc.action, "allow")
        self.assertFalse(calls_log.exists())

        # 3. Antigravity Stop with fully_idle=True and seeded events.jsonl + harness.db
        #    -> process-events ONLY in event.cwd's git root
        sess_scratch = self.repo / ".scratch" / f"session-{sid}"
        sess_scratch.mkdir(parents=True, exist_ok=True)
        (sess_scratch / "events.jsonl").write_text(
            '{"t":"2026-12-29T22:00:00Z","type":"hook_fire","src":"sog"}\n',
            encoding="utf-8",
            newline="\n",
        )
        hdb_path = self.repo / ".aitools" / "harness.db"
        hdb_path.parent.mkdir(parents=True, exist_ok=True)
        hdb_path.write_bytes(b"")

        ev_idle = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id=sid,
            cwd=str(self.nested_cwd),
            fully_idle=True,
        )
        orig_cwd = os.getcwd()
        try:
            os.chdir(self.outside_dir)
            v_idle = harness_db_sessionend.evaluate(ev_idle, self._ctx("antigravity", cwd=None), {})
        finally:
            os.chdir(orig_cwd)

        self.assertEqual(v_idle.hook_id, "harness-db-sessionend")
        self.assertEqual(v_idle.action, "allow")
        self.assertEqual(v_idle.context, "")
        self.assertEqual(v_idle.log_lines, [])
        calls = [json.loads(line) for line in calls_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(calls, [{"argv": ["process-events", "--session", sid], "cwd": str(self.repo.resolve())}])

    def test_harness_db_sessionend_antigravity_stop_checkpoint_skips_missing_prereqs(self) -> None:
        """Me7bd-002 Obs 1: missing session dir, events.jsonl, or harness.db skips cleanly
        with zero log lines and zero subprocess spawn; legacy 10-char dir still runs."""
        calls_log = self.tmp_path / "hdb-stop-skip-calls.jsonl"
        self._write_fake_harness_db(calls_log)
        sid = "resumed-conv-1234567890"
        ev = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id=sid,
            cwd=str(self.nested_cwd),
            fully_idle=True,
        )
        hdb_path = self.repo / ".aitools" / "harness.db"
        hdb_path.parent.mkdir(parents=True, exist_ok=True)
        hdb_path.write_bytes(b"")

        # 1. Missing .scratch/session-<sid>/ (resumed/branched session without SessionStart)
        v_nodir = harness_db_sessionend.evaluate(ev, self._ctx("antigravity", cwd=None), {})
        self.assertEqual(v_nodir.action, "allow")
        self.assertEqual(v_nodir.context, "")
        self.assertEqual(v_nodir.log_lines, [])
        self.assertFalse(calls_log.exists(), "must not spawn harness-db.py when session dir is missing")

        # 2. Session dir exists, but events.jsonl is absent
        sess_dir = self.repo / ".scratch" / f"session-{sid}"
        sess_dir.mkdir(parents=True, exist_ok=True)
        v_noev = harness_db_sessionend.evaluate(ev, self._ctx("antigravity", cwd=None), {})
        self.assertEqual(v_noev.action, "allow")
        self.assertEqual(v_noev.log_lines, [])
        self.assertFalse(calls_log.exists(), "must not spawn harness-db.py when events.jsonl is missing")

        # 3. events.jsonl exists, but .aitools/harness.db is absent
        (sess_dir / "events.jsonl").write_text('{"t":"2026-12-29T22:00:00Z","type":"hook_fire","src":"sog"}\n', encoding="utf-8")
        hdb_path.unlink()
        v_nodb = harness_db_sessionend.evaluate(ev, self._ctx("antigravity", cwd=None), {})
        self.assertEqual(v_nodb.action, "allow")
        self.assertEqual(v_nodb.log_lines, [])
        self.assertFalse(calls_log.exists(), "must not spawn harness-db.py when harness.db is missing")

        # 4. Legacy 10-char session dir with events.jsonl + harness.db DOES run process-events
        shutil.rmtree(sess_dir)
        legacy_dir = self.repo / ".scratch" / f"session-{sid[:10]}"
        legacy_dir.mkdir(parents=True, exist_ok=True)
        (legacy_dir / "events.jsonl").write_text('{"t":"2026-12-29T22:00:00Z","type":"hook_fire","src":"sog"}\n', encoding="utf-8")
        hdb_path.write_bytes(b"")
        v_legacy = harness_db_sessionend.evaluate(ev, self._ctx("antigravity", cwd=None), {})
        self.assertEqual(v_legacy.action, "allow")
        self.assertEqual(v_legacy.log_lines, [])
        calls = [json.loads(line) for line in calls_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(calls, [{"argv": ["process-events", "--session", sid], "cwd": str(self.repo.resolve())}])

    def test_harness_db_sessionend_antigravity_stop_checkpoint_real_harness_db_e2e(self) -> None:
        """Real scripts/harness-db.py E2E: skips cleanly before init/events, persists KPI rows when present."""
        real_helper = self.bin_dir / "harness-db.py"
        shutil.copy2(REPO_ROOT / "scripts" / "harness-db.py", real_helper)
        real_env = {**os.environ, "HOME": str(self.home), "USERPROFILE": str(self.home), "DD_API_KEY": ""}
        sid = "agy-e2e-stop-0001"
        ev = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id=sid,
            cwd=str(self.nested_cwd),
            fully_idle=True,
        )

        orig_cwd = os.getcwd()
        try:
            os.chdir(self.outside_dir)
            # Before init / SessionStart -> clean skip, zero errors
            v_before = harness_db_sessionend.evaluate(ev, self._ctx("antigravity", cwd=None), {})
        finally:
            os.chdir(orig_cwd)
        self.assertEqual(v_before.action, "allow")
        self.assertEqual(v_before.log_lines, [])

        # Initialize real Harness DB and seed events.jsonl
        subprocess.run(
            [sys.executable, str(real_helper), "init"],
            cwd=str(self.repo),
            env=real_env,
            check=True,
            capture_output=True,
        )
        sess_scratch = self.repo / ".scratch" / f"session-{sid}"
        sess_scratch.mkdir(parents=True, exist_ok=True)
        (sess_scratch / "events.jsonl").write_text(
            '{"t":"2026-12-29T22:00:00Z","type":"hook_fire","src":"sog"}\n'
            '{"t":"2026-12-29T22:00:05Z","type":"hook_warn","src":"gsg","d":{"target":"glossary.json"}}\n',
            encoding="utf-8",
            newline="\n",
        )

        try:
            os.chdir(self.outside_dir)
            v_after = harness_db_sessionend.evaluate(ev, self._ctx("antigravity", cwd=None), {})
        finally:
            os.chdir(orig_cwd)
        self.assertEqual(v_after.action, "allow")
        self.assertEqual(v_after.context, "")
        self.assertEqual(v_after.log_lines, [])

        hdb_file = self.repo / ".aitools" / "harness.db"
        conn = sqlite3.connect(str(hdb_file))
        try:
            rows = {
                row[0]: row[1]
                for row in conn.execute(
                    "SELECT metric_name, metric_value FROM kpi_events WHERE session_id = ?",
                    (sid,),
                )
            }
        finally:
            conn.close()
        self.assertEqual(rows.get("guard.fireCount"), 2.0)
        self.assertEqual(rows.get("guard.warnCount"), 1.0)

    def test_harness_db_process_events_emits_diagnostic_stderr_on_failure(self) -> None:
        """Real scripts/harness-db.py cmd_process_events prints diagnostic stderr on exit 1
        so callers never log opaque 'exited 1: exit 1'."""
        real_helper = self.bin_dir / "harness-db.py"
        shutil.copy2(REPO_ROOT / "scripts" / "harness-db.py", real_helper)
        real_env = {**os.environ, "HOME": str(self.home), "USERPROFILE": str(self.home), "DD_API_KEY": ""}

        # 1. No session ID and no .current-session
        r_noid = subprocess.run(
            [sys.executable, str(real_helper), "process-events"],
            cwd=str(self.repo),
            env=real_env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(r_noid.returncode, 1)
        self.assertIn("No session ID specified", r_noid.stderr)

        # 2. Missing session scratch directory
        r_nodir = subprocess.run(
            [sys.executable, str(real_helper), "process-events", "--session", "missing-sid-999"],
            cwd=str(self.repo),
            env=real_env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(r_nodir.returncode, 1)
        self.assertIn("Session directory not found", r_nodir.stderr)

        # 3. Session dir + events.jsonl present, but .aitools/harness.db missing
        sid = "diag-no-db-1"
        sdir = self.repo / ".scratch" / f"session-{sid}"
        sdir.mkdir(parents=True, exist_ok=True)
        (sdir / "events.jsonl").write_text('{"t":"2026-12-29T22:00:00Z","type":"hook_fire","src":"sog"}\n', encoding="utf-8")
        r_nodb = subprocess.run(
            [sys.executable, str(real_helper), "process-events", "--session", sid],
            cwd=str(self.repo),
            env=real_env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(r_nodb.returncode, 1)
        self.assertIn("Harness DB not found", r_nodb.stderr)

        # 4. Genuine subprocess failure during Stop checkpoint logs diagnostic stderr (not 'exit 1: exit 1')
        calls_log = self.tmp_path / "hdb-stop-fail.jsonl"
        self._write_fake_harness_db(calls_log, fail_cmd="process-events")
        hdb_path = self.repo / ".aitools" / "harness.db"
        hdb_path.parent.mkdir(parents=True, exist_ok=True)
        hdb_path.write_bytes(b"")
        ev_fail = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id=sid,
            cwd=str(self.nested_cwd),
            fully_idle=True,
        )
        v_fail = harness_db_sessionend.evaluate(ev_fail, self._ctx("antigravity", cwd=None), {})
        self.assertEqual(v_fail.action, "allow")
        self.assertTrue(any("process-events failed" in line for line in v_fail.log_lines))
        self.assertFalse(any("exited 1: exit 1" in line for line in v_fail.log_lines))


def _mk_skill(skill_dir: Path, *frontmatter_lines: str, crlf: bool = False) -> Path:
    """Create `<skill_dir>/SKILL.md` with given YAML frontmatter lines."""
    skill_dir.mkdir(parents=True, exist_ok=True)
    eol = "\r\n" if crlf else "\n"
    content = eol.join(["---", *frontmatter_lines, "---", "", "# Body", ""])
    target = skill_dir / "SKILL.md"
    target.write_bytes(content.encode("utf-8"))
    return target


class SubagentSkillsListTests(unittest.TestCase):
    """Tests for child-scoped subagent_skills_list.py (Review Focus #6 / PR #205 B-2 & B-4 + ~/.gemini/ roots)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.grok_home = self.tmp_path / "grok_home"
        self.grok_home.mkdir()
        self.state_tmp = self.tmp_path / "state_tmp"
        self.state_tmp.mkdir()
        self.nogit = self.tmp_path / "nogit"
        self.nogit.mkdir()
        self.proj = self.tmp_path / "proj"
        _make_git_repo(self.proj)
        self.hooks_root = self.tmp_path / "hooks"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code", cwd: Path | None = None, home: Path | None = None):
        h = home if home is not None else self.home
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=cwd if cwd is not None else self.nogit,
            env={"HOME": str(h), "USERPROFILE": str(h)},
        )

    def _cfg(self, extra_env: dict[str, str] | None = None, **extra: Any) -> dict[str, Any]:
        env: dict[str, str] = {
            "GROK_HOME": str(self.grok_home),
            "CLAUDE_PROJECT_DIR": str(self.proj),
            "GROK_SESSION_ID": "",
        }
        if extra_env:
            env.update(extra_env)
        cfg: dict[str, Any] = {"tmp_root": str(self.state_tmp), "env": env}
        cfg.update(extra)
        return cfg

    def test_subagent_skills_list_child_scoped_and_gemini_roots(self) -> None:
        """Review Focus #6: NEVER fires on parent PreToolUse(subagent); fires on Claude
        subagent_start, Grok first child post_tool_use (once-only O_EXCL + 7d prune),
        and gated Antigravity session_start/pre_model(0); scans all roots including
        .agents/skills and ~/.gemini/ (3-state plugins + builtin), respects retired
        manifest in user/harness dirs only, and preserves UTF-8 without mojibake (B-4)."""
        cu = self.home / ".claude" / "skills"
        au = self.home / ".aitools" / "skills"
        curu = self.home / ".cursor" / "skills"
        gem_cfg = self.home / ".gemini" / "config"
        gem_skills = gem_cfg / "skills"
        gem_plugins = gem_cfg / "plugins"
        gem_builtin = self.home / ".gemini" / "antigravity" / "builtin" / "skills"

        # Project roots (.claude, .grok, .cursor, .agents)
        _mk_skill(self.proj / ".claude" / "skills" / "retiredskill", "name: retiredskill", "description: Retired but project.")
        _mk_skill(self.proj / ".claude" / "skills" / "dup", "name: dup", "description: Dup from project.")
        _mk_skill(self.proj / ".agents" / "skills" / "agentskill", "name: agentskill", "description: Project .agents skill.")

        # Claude user frontmatter shapes, nesting, skips, CRLF
        _mk_skill(cu / "plain", "name: plain", "description: Plain one-line description.")
        _mk_skill(cu / "dq", "name: dq", 'description: "Double quoted over', '  several lines with \\"escaped\\" quotes."')
        _mk_skill(cu / "sq", "name: sq", "description: 'Single quoted it''s", "  fine.'")
        _mk_skill(cu / "folded", "name: folded", "description: >-", "  Folded block", "  over lines.")
        _mk_skill(cu / "folded2", "name: folded2", "description: >", "  Folded with metadata", "  after.", "metadata:", '  short-description: "not this"')
        _mk_skill(cu / "literal", "name: literal", "description: |-", "  Literal block", "  kept on one line.")
        _mk_skill(cu / "noname", "description: No name key.")
        _mk_skill(cu / "dirname-x", "name: other-name", "description: Name differs from dir.")
        _mk_skill(cu / "synced" / "abc-123" / "nested-skill", "name: nested-skill", "description: Two levels down.")
        _mk_skill(cu / "group" / "onelevel", "name: onelevel", "description: One level down.")
        _mk_skill(cu / "crlf", "name: crlf", "description: CRLF file.", crlf=True)
        (cu / "notaskill").mkdir(parents=True, exist_ok=True)
        (cu / "notaskill" / "README.md").write_text("not a skill\n", encoding="utf-8")
        _mk_skill(cu / ".hidden", "name: hidden", "description: Dot dir.")
        _mk_skill(cu / "old.bak.2026-11-15T183001Z", "name: oldbak", "description: Backup dir.")
        _mk_skill(cu / "retiredskill", "name: retiredskill", "description: Retired in user scope.")
        _mk_skill(cu / "retiredonly", "name: retiredonly", "description: Retired, user scope only.")

        # Aitools harness & manifest + Cursor user
        au.mkdir(parents=True, exist_ok=True)
        (au / ".aitools-skills-manifest").write_text(
            "# aitools skills manifest v1\nplain\tshared\nretiredskill\tretired\nretiredonly\tretired\n",
            encoding="utf-8",
            newline="\n",
        )
        _mk_skill(au / "retiredskill", "name: retiredskill", "description: Retired in harness scope.")
        _mk_skill(au / "harnessonly", "name: harnessonly", "description: Only in the harness copy.")
        _mk_skill(curu / "cursoronly", "name: cursoronly", "description: Cursor user skill.")

        # Grok user & bundled
        _mk_skill(self.grok_home / "skills" / "dup", "name: dup", "description: Dup from grok.")
        _mk_skill(self.grok_home / "skills" / "grokone", "name: grokone", "description: Grok user skill.")
        _mk_skill(self.grok_home / "bundled" / "skills" / "bundledone", "name: bundledone", "description: Grok bundled skill.")
        (self.grok_home / "bundled" / "skills" / "shared" / "lib").mkdir(parents=True, exist_ok=True)

        # Antigravity ~/.gemini/ roots with 3-state plugin enablement
        _mk_skill(gem_skills / "gemuser", "name: gemuser", "description: Antigravity user skill.")
        _mk_skill(gem_skills / "retiredonly", "name: retiredonly", "description: Retired in gemini user scope.")
        # Plugin A: enabled by default (not in config.json, no disabled flag)
        _mk_skill(gem_plugins / "alpha-plugin" / "skills" / "plugalpha", "name: plugalpha", "description: Enabled plugin skill.")
        # Plugin B: disabled via config.json.plugins["beta-plugin"].enabled = false
        _mk_skill(gem_plugins / "beta-plugin" / "skills" / "plugbeta", "name: plugbeta", "description: Disabled by config.json.")
        # Plugin C: disabled via plugin.json {"disabled": true}
        _mk_skill(gem_plugins / "gamma-plugin" / "skills" / "pluggamma", "name: pluggamma", "description: Disabled by plugin.json.")
        (gem_plugins / "gamma-plugin" / "plugin.json").write_text(json.dumps({"disabled": True}), encoding="utf-8")
        # Plugin D: plugin.json disabled=true BUT overridden to enabled=true in config.json
        _mk_skill(gem_plugins / "delta-plugin" / "skills" / "plugdelta", "name: plugdelta", "description: Re-enabled by config.json.")
        (gem_plugins / "delta-plugin" / ".antigravity-plugin").mkdir(parents=True, exist_ok=True)
        (gem_plugins / "delta-plugin" / ".antigravity-plugin" / "plugin.json").write_text(json.dumps({"disabled": True}), encoding="utf-8")
        # Plugin E: .hidden plugin dir skipped
        _mk_skill(gem_plugins / ".hidden-plugin" / "skills" / "plughid", "name: plughid", "description: Hidden plugin.")
        gem_cfg.mkdir(parents=True, exist_ok=True)
        (gem_cfg / "config.json").write_text(
            json.dumps(
                {
                    "plugins": {
                        "beta-plugin": {"enabled": False},
                        "delta-plugin": {"enabled": True},
                    }
                }
            ),
            encoding="utf-8",
        )
        _mk_skill(gem_builtin / "builtinone", "name: builtinone", "description: Antigravity builtin skill.")

        # --- 1. NEVER fires on parent-scoped pre_tool_use(subagent) across ALL harnesses ---
        for harness_id, tool_name in (
            ("claude-code", "Agent"),
            ("grok-tui", "spawn_subagent"),
            ("antigravity", "invoke_subagent"),
            ("cursor", "Task"),
        ):
            with self.subTest(parent_pre_tool_use=harness_id):
                ev_pre = CanonicalEvent(
                    harness=harness_id,
                    event="pre_tool_use",
                    session_id="parent-1",
                    cwd=str(self.proj),
                    capability="subagent",
                    native_tool=tool_name,
                    prompt="Do work",
                    subagent_type="general-purpose",
                )
                v_pre = subagent_skills_list.evaluate(ev_pre, self._ctx(harness_id, cwd=self.proj), self._cfg())
                self.assertEqual(v_pre.action, "allow")
                self.assertEqual(v_pre.context, "")
                self.assertEqual(v_pre.telemetry, [])

        # --- 2. Claude Code SubagentStart: full fixture & precedence ---
        ev_ss = CanonicalEvent(
            harness="claude-code",
            event="subagent_start",
            session_id="s1",
            cwd=str(self.nogit),
            subagent_type="general-purpose",
        )
        v_ss = subagent_skills_list.evaluate(ev_ss, self._ctx("claude-code"), self._cfg())
        self.assertEqual(v_ss.hook_id, "subagent-skills-list")
        self.assertEqual(v_ss.action, "allow")
        self.assertEqual(v_ss.log_lines, [])
        ctx_text = v_ss.context
        self.assertIn("[skills-list] Skills available to you, gathered when this subagent started", ctx_text)
        self.assertIn("- plain: Plain one-line description.", ctx_text)
        self.assertIn('- dq: Double quoted over several lines with "escaped" quotes.', ctx_text)
        self.assertIn("- sq: Single quoted it's fine.", ctx_text)
        self.assertIn("- folded: Folded block over lines.", ctx_text)
        self.assertIn("- folded2: Folded with metadata after.", ctx_text)
        self.assertNotIn("not this", ctx_text)
        self.assertIn("- literal: Literal block kept on one line.", ctx_text)
        self.assertIn("- crlf: CRLF file.", ctx_text)
        self.assertIn("- noname: No name key.", ctx_text)
        self.assertIn("- other-name [dirname-x]: Name differs from dir.", ctx_text)
        self.assertIn("synced/abc-123 (claude user, nested;", ctx_text)
        self.assertIn("- nested-skill: Two levels down.", ctx_text)
        self.assertIn("- onelevel: One level down.", ctx_text)
        self.assertNotIn("notaskill", ctx_text)
        self.assertNotIn("Dot dir.", ctx_text)
        self.assertNotIn("Backup dir.", ctx_text)
        self.assertNotIn("Retired in user scope.", ctx_text)
        self.assertNotIn("Retired in harness scope.", ctx_text)
        self.assertNotIn("retiredonly", ctx_text)
        self.assertIn("- retiredskill: Retired but project.", ctx_text)
        self.assertIn("- agentskill: Project .agents skill.", ctx_text)
        self.assertIn("- harnessonly: Only in the harness copy.", ctx_text)
        self.assertIn("- cursoronly: Cursor user skill.", ctx_text)
        self.assertIn("- dup: Dup from project.", ctx_text)
        self.assertNotIn("Dup from grok.", ctx_text)
        self.assertIn("- grokone: Grok user skill.", ctx_text)
        self.assertIn("- bundledone: Grok bundled skill.", ctx_text)
        self.assertNotIn("- shared", ctx_text)
        # Antigravity ~/.gemini/ roots + 3-state plugin enablement
        self.assertIn("- gemuser: Antigravity user skill.", ctx_text)
        self.assertIn("- plugalpha: Enabled plugin skill.", ctx_text)
        self.assertNotIn("plugbeta", ctx_text)
        self.assertNotIn("pluggamma", ctx_text)
        self.assertIn("- plugdelta: Re-enabled by config.json.", ctx_text)
        self.assertNotIn("plughid", ctx_text)
        self.assertIn("- builtinone: Antigravity builtin skill.", ctx_text)
        # Precedence order: project before grok bundled before antigravity builtin
        self.assertLess(ctx_text.index("(project;"), ctx_text.index("(grok bundled;"))
        self.assertLess(ctx_text.index("(grok bundled;"), ctx_text.index("(antigravity builtin;"))
        # Telemetry
        self.assertEqual(len(v_ss.telemetry), 1)
        self.assertEqual(v_ss.telemetry[0]["type"], "hook_fire")
        self.assertEqual(v_ss.telemetry[0]["src"], "ssl")
        self.assertEqual(v_ss.telemetry[0]["event"], "SubagentStart")
        self.assertEqual(v_ss.telemetry[0]["d"]["truncated"], 0)
        self.assertEqual(v_ss.telemetry[0]["d"]["chars"], len(ctx_text))

        # --- 3. Grok Build PostToolUse child channel: once-only O_EXCL + 7d prune + main-session silent ---
        md = state_dir_path("skills-list", tmp_root=self.state_tmp)
        # Main session (subagent_context_type == "") -> silent, no marker dir created
        ev_main = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="main-1",
            cwd=str(self.nogit),
            subagent_context_type="",
        )
        v_main = subagent_skills_list.evaluate(ev_main, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_main.context, "")
        self.assertEqual(v_main.telemetry, [])
        self.assertFalse(md.parent.exists())

        # Child with empty / '.' / '..' id -> silent
        for bad_cid in ("", ".", ".."):
            ev_bad_c = CanonicalEvent(
                harness="grok-tui",
                event="post_tool_use",
                session_id=bad_cid,
                cwd=str(self.nogit),
                subagent_context_type="general-purpose",
            )
            self.assertEqual(subagent_skills_list.evaluate(ev_bad_c, self._ctx("grok-tui"), self._cfg()).context, "")

        # Child first PostToolUse -> fires once, creates marker, matches SubagentStart body
        ev_child1 = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="child-1",
            cwd=str(self.nogit),
            subagent_context_type="general-purpose",
        )
        v_c1 = subagent_skills_list.evaluate(ev_child1, self._ctx("grok-tui"), self._cfg())
        self.assertIn("gathered at this subagent's first tool call", v_c1.context)
        self.assertIn("Grok Build delivers no SubagentStart context", v_c1.context)
        self.assertEqual(v_c1.context.splitlines()[1:], v_ss.context.splitlines()[1:])
        self.assertTrue((md / "child-1").is_file())
        self.assertEqual(v_c1.telemetry[0]["event"], "PostToolUse")

        # Second PostToolUse for same child -> silent
        v_c1_again = subagent_skills_list.evaluate(ev_child1, self._ctx("grok-tui"), self._cfg())
        self.assertEqual(v_c1_again.context, "")
        self.assertEqual(v_c1_again.telemetry, [])

        # Sanitized child id with traversal stays inside marker dir
        ev_trav = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="../evil/x",
            cwd=str(self.nogit),
            subagent_context_type="general-purpose",
        )
        v_trav = subagent_skills_list.evaluate(ev_trav, self._ctx("grok-tui"), self._cfg())
        self.assertIn("- plain: Plain one-line description.", v_trav.context)
        self.assertTrue((md / ".._evil_x").is_file())
        self.assertFalse((md.parent / "evil").exists())

        # 7-day marker pruning removes old regular file and keeps fresh file
        old_mark = md / "old-child"
        fresh_mark = md / "fresh-child"
        old_mark.write_text("x", encoding="utf-8")
        fresh_mark.write_text("x", encoding="utf-8")
        old_ts = time.time() - (8 * 86400)
        os.utime(old_mark, (old_ts, old_ts))
        ev_prune = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="child-prune",
            cwd=str(self.nogit),
            subagent_context_type="general-purpose",
        )
        v_prune = subagent_skills_list.evaluate(ev_prune, self._ctx("grok-tui"), self._cfg())
        self.assertIn("- plain:", v_prune.context)
        self.assertFalse(old_mark.exists())
        self.assertTrue(fresh_mark.is_file())
        self.assertTrue((md / "child-prune").is_file())

        # Parallel first tool calls via O_EXCL: strictly ONE delivers the list
        ev_race = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="child-race",
            cwd=str(self.nogit),
            subagent_context_type="general-purpose",
        )
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = list(
                pool.map(
                    lambda _: subagent_skills_list.evaluate(ev_race, self._ctx("grok-tui"), self._cfg()),
                    range(4),
                )
            )
        delivered = [r for r in results if r.context]
        self.assertEqual(len(delivered), 1)

        # --- 4. Antigravity gating (default off; enabled via config["antigravity_enabled"]=True) ---
        ev_agy_ss = CanonicalEvent(harness="antigravity", event="session_start", session_id="agy-1", cwd=str(self.proj))
        ev_agy_pm0 = CanonicalEvent(harness="antigravity", event="pre_model", session_id="agy-1", cwd=str(self.proj), invocation_num=0)
        ev_agy_pm1 = CanonicalEvent(harness="antigravity", event="pre_model", session_id="agy-1", cwd=str(self.proj), invocation_num=1)
        # Default: silent
        self.assertEqual(subagent_skills_list.evaluate(ev_agy_ss, self._ctx("antigravity"), self._cfg()).context, "")
        self.assertEqual(subagent_skills_list.evaluate(ev_agy_pm0, self._ctx("antigravity"), self._cfg()).context, "")
        # Enabled: fires on session_start and pre_model(0), silent on pre_model(1)
        v_agy_ss = subagent_skills_list.evaluate(ev_agy_ss, self._ctx("antigravity"), self._cfg(antigravity_enabled=True))
        self.assertIn("- plugalpha: Enabled plugin skill.", v_agy_ss.context)
        v_agy_pm0 = subagent_skills_list.evaluate(ev_agy_pm0, self._ctx("antigravity"), self._cfg(antigravity_enabled=True))
        self.assertIn("- builtinone: Antigravity builtin skill.", v_agy_pm0.context)
        self.assertEqual(
            subagent_skills_list.evaluate(ev_agy_pm1, self._ctx("antigravity"), self._cfg(antigravity_enabled=True)).context,
            "",
        )

        # --- 5. B-4 UTF-8 path + em-dash without mojibake (unit + dispatch.py E2E) ---
        u8_proj = self.tmp_path / "caf\u00e9"
        _mk_skill(u8_proj / ".claude" / "skills" / "u8-skill", "name: u8-skill", "description: Test \u2014 em-dash description.")
        empty_home = self.tmp_path / "emptyhome"
        empty_home.mkdir()
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "subagent-skills-list",
                    "event": "subagent_start",
                    "group": "lifecycle",
                    "harnesses": ["claude-code"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.subagent_skills_list",
                }
            ],
        )
        with mock.patch.dict(
            os.environ,
            {
                "CLAUDE_PROJECT_DIR": str(u8_proj),
                "GROK_HOME": str(self.tmp_path / "nogrok"),
            },
        ):
            rc_u8, out_u8, err_u8 = _run_dispatch(
                harness="claude-code",
                native_event="SubagentStart",
                payload={"session_id": "u8-1", "cwd": str(self.nogit), "hook_event_name": "SubagentStart"},
                hooks_root=self.hooks_root,
                home_dir=empty_home,
            )
        self.assertEqual(rc_u8, 0)
        decoded_ctx = json.loads(out_u8)["hookSpecificOutput"]["additionalContext"]
        self.assertIn("caf\u00e9/.claude/skills", decoded_ctx)
        self.assertIn("- u8-skill: Test \u2014 em-dash description.", decoded_ctx)
        self.assertNotIn("\u00c3\u00a9", decoded_ctx)
        self.assertEqual(err_u8.strip(), decoded_ctx)

        # Git toplevel discovery from nested subdirectory when CLAUDE_PROJECT_DIR is unset
        nested_sub = self.proj / "deep" / "sub"
        nested_sub.mkdir(parents=True)
        ev_nested = CanonicalEvent(
            harness="claude-code",
            event="subagent_start",
            session_id="git-top-1",
            cwd=str(nested_sub),
        )
        v_nested = subagent_skills_list.evaluate(
            ev_nested,
            self._ctx("claude-code", cwd=nested_sub, home=empty_home),
            {"tmp_root": str(self.state_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertIn("- dup: Dup from project.", v_nested.context)
        self.assertIn("- agentskill: Project .agents skill.", v_nested.context)

        # --- 6. NB-10 PROJECT == HOME honors retired manifest; unset home still lists project ---
        ev_ph = CanonicalEvent(harness="claude-code", event="subagent_start", session_id="ph-1", cwd=str(self.home))
        v_ph = subagent_skills_list.evaluate(
            ev_ph,
            self._ctx("claude-code", cwd=self.home),
            self._cfg({"CLAUDE_PROJECT_DIR": str(self.home)}),
        )
        self.assertNotIn("Retired in user scope.", v_ph.context)

        v_nohome = subagent_skills_list.evaluate(
            ev_ss,
            self._ctx("claude-code", cwd=self.nogit),
            {"tmp_root": str(self.state_tmp), "home": "", "env": {"CLAUDE_PROJECT_DIR": str(self.proj), "GROK_HOME": ""}},
        )
        self.assertIn("- dup: Dup from project.", v_nohome.context)

    def test_subagent_skills_list_budget_ladder_and_fallback(self) -> None:
        """Verifies <= 9,000-char 160..60,0 description ladder, skill drop + count, empty roots, and scan fallback."""
        long_desc = "Long description " + " ".join(f"word{i}" for i in range(28))

        # 60 long skills -> descriptions trimmed below 160 with ..., all 60 still listed
        home2 = self.tmp_path / "home2"
        for i in range(60):
            _mk_skill(home2 / ".claude" / "skills" / f"skill-{i}", f"name: skill-{i}", f"description: {long_desc}")
        ev = CanonicalEvent(harness="claude-code", event="subagent_start", session_id="b1", cwd=str(self.nogit))
        v60 = subagent_skills_list.evaluate(
            ev,
            self._ctx("claude-code", cwd=self.nogit, home=home2),
            {"tmp_root": str(self.state_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertEqual(v60.action, "allow")
        self.assertLessEqual(len(v60.context), 9000)
        self.assertIn("- skill-59: Long", v60.context)
        self.assertIn("...", v60.context)
        self.assertNotIn("word18", v60.context)
        self.assertIn("word14", v60.context)
        self.assertNotIn("more skills not listed", v60.context)
        self.assertEqual(v60.telemetry[0]["d"]["truncated"], 1)

        # 320 long skills -> descriptions omitted + lowest-precedence dropped + closing count
        home3 = self.tmp_path / "home3"
        for i in range(320):
            _mk_skill(
                home3 / ".claude" / "skills" / f"a-rather-long-skill-name-{i}",
                f"name: a-rather-long-skill-name-{i}",
                f"description: {long_desc}",
            )
        v320 = subagent_skills_list.evaluate(
            ev,
            self._ctx("claude-code", cwd=self.nogit, home=home3),
            {"tmp_root": str(self.state_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertEqual(v320.action, "allow")
        self.assertLessEqual(len(v320.context), 9000)
        self.assertNotIn("Long description", v320.context)
        self.assertIn("more skills not listed: list the SKILL.md files under the directories above.)", v320.context)
        self.assertIn("Skill directories scanned:", v320.context)
        self.assertEqual(v320.telemetry[0]["d"]["truncated"], 1)

        # No skill directories at all -> clean message
        empty_home = self.tmp_path / "empty_home"
        empty_home.mkdir()
        v_empty = subagent_skills_list.evaluate(
            ev,
            self._ctx("claude-code", cwd=self.nogit, home=empty_home),
            {"tmp_root": str(self.state_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertEqual(v_empty.action, "allow")
        self.assertIn("found no skills when this subagent started", v_empty.context)

        # Internal scan error -> fallback context naming existing dirs + fallback: 1 telemetry
        with mock.patch.object(subagent_skills_list, "_collect_skills", side_effect=RuntimeError("boom")):
            v_fb = subagent_skills_list.evaluate(
                ev,
                self._ctx("claude-code", cwd=self.nogit, home=home2),
                {"tmp_root": str(self.state_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
            )
        self.assertEqual(v_fb.action, "allow")
        self.assertIn("could not build the skills list when this subagent started", v_fb.context)
        self.assertIn("Skill directories that exist:", v_fb.context)
        self.assertIn(".claude/skills", v_fb.context)
        self.assertEqual(v_fb.telemetry[0]["d"].get("fallback"), 1)
        self.assertTrue(any("boom" in line for line in v_fb.log_lines))

    @unittest.skipIf(os.name == "nt", "POSIX-only symlink and 0700 mode security checks")
    def test_subagent_skills_list_posix_b2_symlink_and_mode_refusal(self) -> None:
        """PR #205 B-2: 0700 dirs, 0600 markers, symlink & loose-mode refusal without touching victim."""
        _mk_skill(self.home / ".claude" / "skills" / "plain", "name: plain", "description: Plain skill.")

        # Verify 0700 dir and 0600 marker modes
        ev = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="mode-child",
            cwd=str(self.nogit),
            subagent_context_type="general-purpose",
        )
        v_ok = subagent_skills_list.evaluate(ev, self._ctx("grok-tui"), self._cfg())
        self.assertIn("- plain: Plain skill.", v_ok.context)
        md = state_dir_path("skills-list", tmp_root=self.state_tmp)
        self.assertEqual(stat.S_IMODE(md.parent.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(md.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((md / "mode-child").stat().st_mode), 0o600)

        # Symlink parent dir refused: victim untouched, list still returned, warning logged
        user_tok = os.environ.get("USER") or os.environ.get("USERNAME") or os.environ.get("LOGNAME") or "user"
        parent_name = f"aitools-hooks-{user_tok}"
        sym_tmp = self.tmp_path / "ssl_sym_tmp"
        victim = self.tmp_path / "ssl_victim"
        sym_tmp.mkdir()
        (victim / "skills-list").mkdir(parents=True)
        old_victim = victim / "skills-list" / "old-file"
        old_victim.write_text("precious\n", encoding="utf-8")
        old_ts = time.time() - (10 * 86400)
        os.utime(old_victim, (old_ts, old_ts))
        os.symlink(victim, sym_tmp / parent_name)

        ev_sym = CanonicalEvent(
            harness="grok-tui",
            event="post_tool_use",
            session_id="sym-child",
            cwd=str(self.nogit),
            subagent_context_type="general-purpose",
        )
        v_sym = subagent_skills_list.evaluate(
            ev_sym,
            self._ctx("grok-tui"),
            {"tmp_root": str(sym_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertEqual(v_sym.action, "allow")
        self.assertIn("- plain: Plain skill.", v_sym.context)
        self.assertTrue(any("unsafe" in line.lower() or "symlink" in line.lower() for line in v_sym.log_lines))
        self.assertTrue(old_victim.is_file())
        self.assertFalse((victim / "skills-list" / "sym-child").exists())

        # Loose 0755 skills-list subdir refused: victim untouched, list still returned
        loose_tmp = self.tmp_path / "ssl_loose_tmp"
        loose_md = loose_tmp / parent_name / "skills-list"
        loose_md.mkdir(parents=True)
        os.chmod(loose_tmp / parent_name, 0o700)
        os.chmod(loose_md, 0o755)
        old_loose = loose_md / "old-loose"
        old_loose.write_text("precious2\n", encoding="utf-8")
        os.utime(old_loose, (old_ts, old_ts))
        v_loose = subagent_skills_list.evaluate(
            ev_sym,
            self._ctx("grok-tui"),
            {"tmp_root": str(loose_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertIn("- plain: Plain skill.", v_loose.context)
        self.assertTrue(any("unsafe" in line.lower() for line in v_loose.log_lines))
        self.assertTrue(old_loose.is_file())
        self.assertFalse((loose_md / "sym-child").exists())

    def test_subagent_skills_list_codex_subagent_start_and_home_agents_skills_root(self) -> None:
        """Codex SubagentStart discovers ~/.agents/skills/ (honoring retired manifest),
        stays silent on parent PreToolUse(spawn_agent), and emits valid Codex JSON <= 12,288 B."""
        codex_home = self.tmp_path / "codex_skills_home"
        agents_skills = codex_home / ".agents" / "skills"
        aitools_skills = codex_home / ".aitools" / "skills"
        _mk_skill(
            agents_skills / "codex-agent-skill",
            "name: codex-agent-skill",
            "description: Shared user skill under ~/.agents/skills.",
        )
        _mk_skill(
            agents_skills / "retired-agent-skill",
            "name: retired-agent-skill",
            "description: Retired skill in ~/.agents/skills.",
        )
        aitools_skills.mkdir(parents=True, exist_ok=True)
        (aitools_skills / ".aitools-skills-manifest").write_text(
            "# aitools skills manifest v1\nretired-agent-skill\tretired\n",
            encoding="utf-8",
            newline="\n",
        )

        # Parent-scoped PreToolUse(spawn_agent) MUST stay silent
        ev_parent = CanonicalEvent(
            harness="codex",
            event="pre_tool_use",
            session_id="cx-parent-1",
            cwd=str(self.nogit),
            capability="subagent",
            native_tool="spawn_agent",
            prompt="Run audit",
        )
        v_parent = subagent_skills_list.evaluate(
            ev_parent,
            self._ctx("codex", cwd=self.nogit, home=codex_home),
            {"tmp_root": str(self.state_tmp), "env": {"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")}},
        )
        self.assertEqual(v_parent.context, "")
        self.assertEqual(v_parent.telemetry, [])

        # End-to-end dispatch against real hooks-manifest.json on Codex SubagentStart
        real_hooks_root = REPO_ROOT / "shared" / "hooks"
        rc, out, err = _run_dispatch(
            harness="codex",
            native_event="SubagentStart",
            payload={
                "session_id": "cx-sub-1",
                "cwd": str(self.nogit),
                "agent_type": "worker",
            },
            hooks_root=real_hooks_root,
            home_dir=codex_home,
            group="subagent_start",
            extra_env={"CLAUDE_PROJECT_DIR": "", "GROK_HOME": str(self.tmp_path / "nogrok")},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertLessEqual(len(out.encode("utf-8")), 12_288)
        parsed = json.loads(out)
        self.assertEqual(parsed["hookSpecificOutput"]["hookEventName"], "SubagentStart")
        ctx_text = parsed["hookSpecificOutput"]["additionalContext"]
        self.assertIn("[skills-list]", ctx_text)
        self.assertIn("- codex-agent-skill: Shared user skill under ~/.agents/skills.", ctx_text)
        self.assertNotIn("retired-agent-skill", ctx_text)


class TranscriptParsersTests(unittest.TestCase):
    """Tests for ait_hooks.lib.transcript_parsers (Claude Code & Antigravity JSONL)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_claude_transcript_parser_tail_turns_tools_context_and_corrupt_lines(self) -> None:
        """Parses Claude JSONL tail, stops at last user prompt, counts tools/turns, survives corrupt lines."""
        tx = self.tmp_path / "claude-session.jsonl"
        in_k = "input_" + "tokens"
        out_k = "output_" + "tokens"
        cc_k = "cache_creation_input_" + "tokens"
        cr_k = "cache_read_input_" + "tokens"

        lines = [
            json.dumps({"type": "user", "message": {"role": "user", "content": "earlier prompt"}}),
            json.dumps(
                {
                    "type": "assistant",
                    "message": {
                        "model": "claude-sonnet-4-5",
                        "usage": {in_k: 500, out_k: 50},
                        "content": [{"type": "tool_use", "name": "Read"}],
                    },
                }
            ),
            json.dumps({"type": "user", "message": {"role": "user", "content": "current task prompt"}}),
            json.dumps(
                {
                    "type": "user",
                    "message": {"role": "user", "content": "<task-notification>bg done</task-notification>"},
                }
            ),
            json.dumps(
                {
                    "type": "assistant",
                    "message": {
                        "model": "claude-opus-4-6",
                        "usage": {in_k: 1000, cc_k: 200, cr_k: 300, out_k: 120},
                        "content": [
                            {"type": "tool_use", "name": "Bash"},
                            {"type": "tool_use", "name": "Read"},
                        ],
                    },
                }
            ),
            json.dumps(
                {
                    "type": "user",
                    "message": {"role": "user", "content": [{"type": "tool_result", "content": "ok"}]},
                }
            ),
            "{not valid json at all",
            json.dumps(["a", "list", "not", "dict"]),
            json.dumps(
                {
                    "type": "assistant",
                    "message": {
                        "model": "claude-opus-4-6-20260101",
                        "usage": {in_k: 4000, cc_k: 1000, cr_k: 5000, out_k: 350},
                        "content": [
                            {"type": "tool_use", "name": "Edit"},
                            {"type": "text", "text": "Finished updating the files."},
                        ],
                    },
                }
            ),
        ]
        tx.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")

        parser = transcript_parsers.ClaudeTranscriptParser()
        summary = parser.parse_tail(tx)

        self.assertTrue(summary.has_data)
        self.assertEqual(summary.harness, "claude-code")
        self.assertEqual(summary.model, "claude-opus-4-6-20260101")
        self.assertEqual(summary.context_used, 10000)
        self.assertEqual(summary.context_size, 1_000_000)
        self.assertEqual(summary.context_pct, 1.0)
        self.assertEqual(summary.output_usage, 350)
        self.assertEqual(summary.agentic_turns, 2)
        self.assertEqual(summary.tool_uses, 3)
        self.assertEqual(summary.user_turns, 2)
        self.assertEqual(summary.last_assistant_text, "Finished updating the files.")
        self.assertGreaterEqual(summary.corrupt_lines, 2)
        metrics = summary.to_metrics_dict()
        self.assertEqual(metrics["context_used"], 10000)
        self.assertEqual(metrics["agentic_turns"], 2)
        self.assertEqual(metrics["tool_uses"], 3)

        # Missing, empty, and corrupt-only files return safe empty summaries
        missing = parser.parse_tail(self.tmp_path / "does-not-exist.jsonl")
        self.assertFalse(missing.has_data)
        self.assertEqual(missing.to_metrics_dict(), {})

        empty_tx = self.tmp_path / "empty.jsonl"
        empty_tx.write_text("", encoding="utf-8")
        empty_res = parser.parse_tail(empty_tx)
        self.assertFalse(empty_res.has_data)
        self.assertEqual(empty_res.to_metrics_dict(), {})

        corrupt_tx = self.tmp_path / "corrupt.jsonl"
        corrupt_tx.write_text("{{{broken\nnot-json\n", encoding="utf-8", newline="\n")
        corrupt_res = parser.parse_tail(corrupt_tx)
        self.assertFalse(corrupt_res.has_data)
        self.assertEqual(corrupt_res.corrupt_lines, 2)
        self.assertEqual(corrupt_res.to_metrics_dict(), {})

        # Small max_bytes drops partial leading line without crashing
        tail_res = parser.parse_tail(tx, max_bytes=320)
        self.assertTrue(tail_res.has_data)
        self.assertEqual(tail_res.last_assistant_text, "Finished updating the files.")

    def test_antigravity_transcript_parser_steps_and_factory(self) -> None:
        """Parses Antigravity step JSONL telemetry safely and verifies parser factory dispatch."""
        tx = self.tmp_path / "transcript.jsonl"
        in_k = "input_" + "tokens"
        out_k = "output_" + "tokens"
        cr_k = "cache_read_" + "tokens"

        lines = [
            json.dumps({"step_index": 0, "source": "SYSTEM", "type": "SYSTEM_MESSAGE", "content": "brief"}),
            json.dumps({"step_index": 1, "source": "USER_EXPLICIT", "type": "USER_INPUT", "content": "first ask"}),
            json.dumps(
                {
                    "step_index": 2,
                    "source": "MODEL",
                    "type": "PLANNER_RESPONSE",
                    "model": "gemini-4-neon-high",
                    in_k: 1000,
                    cr_k: 2000,
                    out_k: 100,
                    "tool_calls": [{"name": "read_file"}],
                }
            ),
            json.dumps({"step_index": 3, "source": "USER_EXPLICIT", "type": "USER_INPUT", "content": "second ask"}),
            json.dumps(
                {
                    "step_index": 4,
                    "source": "MODEL",
                    "type": "PLANNER_RESPONSE",
                    "model": "gemini-4-neon-high",
                    in_k: 5000,
                    cr_k: 15000,
                    out_k: 400,
                    "tool_calls": [{"name": "read_file"}, {"name": "edit_file"}],
                }
            ),
            json.dumps({"step_index": 5, "source": "MODEL", "type": "GENERIC", "content": "tool result"}),
            "truncated-corrupt-line{{{",
            json.dumps(
                {
                    "step_index": 6,
                    "source": "MODEL",
                    "type": "PLANNER_RESPONSE",
                    "model": "gemini-4-neon-high",
                    in_k: 6000,
                    cr_k: 24000,
                    out_k: 700,
                    "content": "Completed Antigravity step cleanly.",
                    "tool_calls": [{"name": "run_command"}],
                }
            ),
        ]
        tx.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")

        agy_parser = transcript_parsers.get_transcript_parser("antigravity")
        self.assertIsInstance(agy_parser, transcript_parsers.AntigravityTranscriptParser)
        self.assertIsInstance(
            transcript_parsers.get_transcript_parser("claude-code"),
            transcript_parsers.ClaudeTranscriptParser,
        )
        self.assertIsInstance(
            transcript_parsers.get_transcript_parser("grok-tui"),
            transcript_parsers.ClaudeTranscriptParser,
        )

        summary = agy_parser.parse_tail(tx)
        self.assertTrue(summary.has_data)
        self.assertEqual(summary.harness, "antigravity")
        self.assertEqual(summary.model, "gemini-4-neon-high")
        self.assertEqual(summary.context_used, 30000)
        self.assertEqual(summary.context_size, 1_000_000)
        self.assertEqual(summary.context_pct, 3.0)
        self.assertEqual(summary.output_usage, 700)
        self.assertEqual(summary.agentic_turns, 2)
        self.assertEqual(summary.tool_uses, 3)
        self.assertEqual(summary.user_turns, 2)
        self.assertEqual(summary.last_assistant_text, "Completed Antigravity step cleanly.")
        self.assertEqual(summary.corrupt_lines, 1)

        # Missing Antigravity transcript fails safe
        self.assertFalse(agy_parser.parse_tail(self.tmp_path / "missing.jsonl").has_data)


def _create_session_db(
    db_path: Path,
    *,
    directives: list[tuple[str, str, str, str | None, str, str]] | None = None,
    feedback: list[tuple[str, str, str | None, str, str]] | None = None,
    observations: list[tuple[str, str, str]] | None = None,
    decisions: list[tuple[str, str, str]] | None = None,
    deviations: list[tuple[str, str]] | None = None,
) -> None:
    """Create a session SQLite DB fixture and always close the handle (Windows safe)."""
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path))
    try:
        conn.execute(
            "CREATE TABLE IF NOT EXISTS commander_directives ("
            "directive_id INTEGER PRIMARY KEY AUTOINCREMENT, "
            "directive_type TEXT, priority TEXT, message TEXT, target TEXT, "
            "status TEXT, created_at TEXT, acknowledged_at TEXT)"
        )
        conn.execute(
            "CREATE TABLE IF NOT EXISTS commander_feedback ("
            "feedback_id INTEGER PRIMARY KEY AUTOINCREMENT, "
            "feedback_type TEXT, message TEXT, target TEXT, "
            "status TEXT, created_at TEXT, acknowledged_at TEXT)"
        )
        conn.execute(
            "CREATE TABLE IF NOT EXISTS observations ("
            "observation_id INTEGER PRIMARY KEY AUTOINCREMENT, "
            "category TEXT, text TEXT, created_at TEXT)"
        )
        conn.execute(
            "CREATE TABLE IF NOT EXISTS decisions ("
            "decision_id TEXT PRIMARY KEY, title TEXT, decided_at TEXT)"
        )
        conn.execute(
            "CREATE TABLE IF NOT EXISTS deviations ("
            "deviation_id INTEGER PRIMARY KEY AUTOINCREMENT, "
            "description TEXT, created_at TEXT)"
        )
        for row in directives or []:
            conn.execute(
                "INSERT INTO commander_directives "
                "(directive_type, priority, message, target, status, created_at) "
                "VALUES (?, ?, ?, ?, ?, ?)",
                row,
            )
        for row in feedback or []:
            conn.execute(
                "INSERT INTO commander_feedback "
                "(feedback_type, message, target, status, created_at) "
                "VALUES (?, ?, ?, ?, ?)",
                row,
            )
        for row in observations or []:
            conn.execute(
                "INSERT INTO observations (category, text, created_at) VALUES (?, ?, ?)",
                row,
            )
        for row in decisions or []:
            conn.execute(
                "INSERT INTO decisions (decision_id, title, decided_at) VALUES (?, ?, ?)",
                row,
            )
        for row in deviations or []:
            conn.execute(
                "INSERT INTO deviations (description, created_at) VALUES (?, ?)",
                row,
            )
        conn.commit()
    finally:
        conn.close()


class CommandChannelStopTests(unittest.TestCase):
    """Tests for command_channel_stop.py (PR #205 filter, continuation guard, SQLite ack, E2E)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"
        self.sid = "5e55a0ee-1111-2222-3333-444455556666"
        self.db_path = self.repo / ".aitools" / "sessions" / f"{self.sid[:10]}.db"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code"):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def _pending_count(self) -> int:
        conn = sqlite3.connect(str(self.db_path))
        try:
            return int(
                conn.execute(
                    "SELECT COUNT(*) FROM commander_directives WHERE status = 'pending'"
                ).fetchone()[0]
            )
        finally:
            conn.close()

    def test_command_channel_stop_skips_shutdown_channel_closed_and_continuation_active(self) -> None:
        """PR #205: skips shutdown/channel_closed Stop and continuation_active=True without acknowledging."""
        _create_session_db(
            self.db_path,
            directives=[
                ("redirect", "flash", "do not lose on shutdown", None, "pending", "2026-12-11T10:00:00Z")
            ],
        )

        for ev in (
            CanonicalEvent(harness="grok-tui", event="stop", session_id=self.sid, cwd=str(self.repo), stop_reason="shutdown"),
            CanonicalEvent(harness="grok-tui", event="stop", session_id=self.sid, cwd=str(self.repo), stop_reason="channel_closed"),
            CanonicalEvent(harness="claude-code", event="stop", session_id=self.sid, cwd=str(self.repo), stop_reason="", continuation_active=True),
            CanonicalEvent(harness="claude-code", event="session_end", session_id=self.sid, cwd=str(self.repo)),
        ):
            v = command_channel_stop.evaluate(ev, self._ctx(ev.harness), {})
            self.assertEqual(v.hook_id, "command-channel-stop")
            self.assertEqual(v.action, "allow")
            self.assertEqual(v.reason, "")
            self.assertEqual(v.telemetry, [])

        self.assertEqual(self._pending_count(), 1, "directive must stay pending when Stop was skipped")

    def test_command_channel_stop_acknowledges_directives_feedback_and_dispatch_e2e(self) -> None:
        """Acknowledges commander_directives + commander_feedback and translates action='continue' across 3 harnesses."""
        _create_session_db(
            self.db_path,
            directives=[
                ("redirect", "flash", "halt wave 3", "task11", "pending", "2026-12-11T10:00:00Z"),
                ("priority", "priority", "check windows paths", None, "pending", "2026-12-11T10:00:01Z"),
            ],
            feedback=[
                ("correction", "use stdlib only", "parsers", "submitted", "2026-12-11T10:00:02Z"),
            ],
        )

        ev = CanonicalEvent(
            harness="claude-code",
            event="stop",
            session_id=self.sid,
            cwd=str(self.repo),
            stop_reason="end_turn",
        )
        verdict = command_channel_stop.evaluate(ev, self._ctx("claude-code"), {})
        self.assertEqual(verdict.hook_id, "command-channel-stop")
        self.assertEqual(verdict.action, "continue")
        self.assertIn("=== COMMANDER DIRECTIVE(S) ===", verdict.reason)
        self.assertIn("[FLASH] REDIRECT (re: task11): halt wave 3", verdict.reason)
        self.assertIn("[PRIORITY] PRIORITY: check windows paths", verdict.reason)
        self.assertIn("CORRECTION (re: parsers): use stdlib only", verdict.reason)
        self.assertIn("=== END DIRECTIVES -- Address these before continuing ===", verdict.reason)
        self.assertEqual(
            verdict.telemetry,
            [{"type": "command_channel", "src": "ccs", "d": {"count": 3}}],
        )
        self.assertEqual(self._pending_count(), 0)

        # Second call with no remaining pending rows returns clean allow
        v2 = command_channel_stop.evaluate(ev, self._ctx("claude-code"), {})
        self.assertEqual(v2.action, "allow")
        self.assertEqual(v2.reason, "")

        # E2E dispatch translation across Claude Code, Antigravity, and Cursor
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "command-channel-stop",
                    "event": "stop",
                    "group": "stop",
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.command_channel_stop",
                }
            ],
        )

        # 1. Claude Code: exit 2 + stderr
        _create_session_db(
            self.db_path,
            directives=[("redirect", "flash", "cc directive", None, "pending", "2026-12-11T10:01:00Z")],
        )
        rc_cc, out_cc, err_cc = _run_dispatch(
            harness="claude-code",
            native_event="Stop",
            payload={"session_id": self.sid, "cwd": str(self.repo), "stop_hook_active": False},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cc, 2)
        self.assertEqual(out_cc, "")
        self.assertIn("[FLASH] REDIRECT: cc directive", err_cc)

        # 2. Antigravity: exit 0 + {"decision":"continue","reason":...}
        _create_session_db(
            self.db_path,
            directives=[("redirect", "flash", "agy directive", None, "pending", "2026-12-11T10:02:00Z")],
        )
        rc_agy, out_agy, err_agy = _run_dispatch(
            harness="antigravity",
            native_event="Stop",
            payload={"conversationId": self.sid, "workspacePaths": [str(self.repo)], "continuationActive": False},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_agy, 0)
        self.assertEqual(err_agy, "")
        parsed_agy = json.loads(out_agy)
        self.assertEqual(parsed_agy["decision"], "continue")
        self.assertIn("[FLASH] REDIRECT: agy directive", parsed_agy["reason"])
        self.assertNotIn("followup_message", parsed_agy)

        # 3. Cursor: exit 0 + {"followup_message":...}
        _create_session_db(
            self.db_path,
            directives=[("redirect", "flash", "cur directive", None, "pending", "2026-12-11T10:03:00Z")],
        )
        rc_cur, out_cur, err_cur = _run_dispatch(
            harness="cursor",
            native_event="stop",
            payload={"conversation_id": self.sid, "workspace_roots": [str(self.repo)], "continuation_active": False},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cur, 0)
        self.assertEqual(err_cur, "")
        parsed_cur = json.loads(out_cur)
        self.assertIn("[FLASH] REDIRECT: cur directive", parsed_cur["followup_message"])
        self.assertNotIn("decision", parsed_cur)

    def test_command_channel_stop_graceful_on_missing_corrupt_or_unsafe_db(self) -> None:
        """Missing DB, corrupt DB file, and unsafe session IDs return clean allow without crashing."""
        # Missing DB
        ev_miss = CanonicalEvent(harness="claude-code", event="stop", session_id=self.sid, cwd=str(self.repo))
        v_miss = command_channel_stop.evaluate(ev_miss, self._ctx("claude-code"), {})
        self.assertEqual(v_miss.action, "allow")
        self.assertEqual(v_miss.log_lines, [])

        # Unsafe session ID
        ev_bad = CanonicalEvent(harness="claude-code", event="stop", session_id="../escape", cwd=str(self.repo))
        v_bad = command_channel_stop.evaluate(ev_bad, self._ctx("claude-code"), {})
        self.assertEqual(v_bad.action, "allow")

        # Corrupt DB file
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self.db_path.write_bytes(b"not a valid sqlite database file")
        v_corrupt = command_channel_stop.evaluate(ev_miss, self._ctx("claude-code"), {})
        self.assertEqual(v_corrupt.action, "allow")
        self.assertTrue(v_corrupt.log_lines)


class IntelligenceStopTests(unittest.TestCase):
    """Tests for intelligence_stop.py (PR #205 filter, transcript parsers, ro SQLite, marker, E2E)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.hooks_root = self.tmp_path / "hooks"
        self.sid = "1a2b3c4d5e-1111-2222-3333-444455556666"
        self.sess_dir = self.repo / ".scratch" / f"session-{self.sid}"
        self.sess_dir.mkdir(parents=True)
        self.db_path = self.repo / ".aitools" / "sessions" / f"{self.sid[:10]}.db"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code", ev: CanonicalEvent | None = None):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            event=ev,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def test_intelligence_stop_skips_shutdown_and_continuation_active(self) -> None:
        """PR #205: skips shutdown/channel_closed Stop and continuation_active=True without writing marker."""
        _create_session_db(
            self.db_path,
            observations=[("operational_learning", "never lose intel on shutdown", "2026-12-11T10:00:00Z")],
        )
        marker = self.sess_dir / ".intelligence-last-check"

        for ev in (
            CanonicalEvent(harness="grok-tui", event="stop", session_id=self.sid, cwd=str(self.repo), stop_reason="shutdown"),
            CanonicalEvent(harness="grok-tui", event="stop", session_id=self.sid, cwd=str(self.repo), stop_reason="channel_closed"),
            CanonicalEvent(harness="claude-code", event="stop", session_id=self.sid, cwd=str(self.repo), continuation_active=True),
        ):
            v = intelligence_stop.evaluate(ev, self._ctx(ev.harness, ev), {})
            self.assertEqual(v.hook_id, "intelligence-stop")
            self.assertEqual(v.action, "allow")
            self.assertEqual(v.reason, "")
            self.assertEqual(v.telemetry, [])
            self.assertFalse(marker.exists(), "marker must not be written when Stop is skipped")

    def test_intelligence_stop_transcript_and_db_ro_and_dispatch_e2e(self) -> None:
        """Tail-parses Claude/Antigravity transcripts, queries DB ro, advances marker, and translates E2E."""
        _create_session_db(
            self.db_path,
            observations=[("operational_learning", "close sqlite handles on Windows", "2026-12-11T10:00:00Z")],
            decisions=[("D-WIN1", "Use contextlib.closing", "2026-12-11T10:00:01Z")],
            deviations=[("Skipped manual check", "2026-12-11T10:00:02Z")],
        )
        in_k = "input_" + "tokens"
        out_k = "output_" + "tokens"
        cr_k = "cache_read_" + "tokens"

        agy_tx = self.tmp_path / "agy-tx.jsonl"
        agy_tx.write_text(
            "\n".join(
                [
                    json.dumps({"step_index": 0, "source": "USER_EXPLICIT", "type": "USER_INPUT", "content": "run"}),
                    json.dumps(
                        {
                            "step_index": 1,
                            "source": "MODEL",
                            "type": "PLANNER_RESPONSE",
                            "model": "gemini-4-neon-high",
                            in_k: 4000,
                            cr_k: 6000,
                            out_k: 250,
                            "tool_calls": [{"name": "read_file"}],
                        }
                    ),
                ]
            )
            + "\n",
            encoding="utf-8",
            newline="\n",
        )

        ev_agy = CanonicalEvent(
            harness="antigravity",
            event="stop",
            session_id=self.sid,
            cwd=str(self.repo),
            transcript_path=str(agy_tx),
            stop_reason="",
        )
        v1 = intelligence_stop.evaluate(ev_agy, self._ctx("antigravity", ev_agy), {})
        self.assertEqual(v1.hook_id, "intelligence-stop")
        self.assertEqual(v1.action, "continue")
        self.assertTrue(v1.reason.startswith("[INTEL] "))
        self.assertIn("obs-1: close sqlite handles on Windows", v1.reason)
        self.assertIn("D-WIN1: Use contextlib.closing", v1.reason)
        self.assertIn("dev-1: Skipped manual check", v1.reason)
        self.assertTrue((self.sess_dir / ".intelligence-last-check").is_file())
        self.assertEqual(len(v1.telemetry), 1)
        self.assertEqual(v1.telemetry[0]["type"], "intelligence_stop")
        self.assertEqual(v1.telemetry[0]["d"]["context_used"], 10000)
        self.assertEqual(v1.telemetry[0]["d"]["agentic_turns"], 1)
        self.assertEqual(v1.telemetry[0]["d"]["tool_uses"], 1)
        self.assertEqual(v1.telemetry[0]["d"]["intel_count"], 3)

        # Second call after marker updated -> no new intel -> clean allow
        v2 = intelligence_stop.evaluate(ev_agy, self._ctx("antigravity", ev_agy), {})
        self.assertEqual(v2.action, "allow")
        self.assertEqual(v2.reason, "")

        # E2E dispatch translation on Claude Code, Antigravity, and Cursor
        _write_manifest(
            self.hooks_root,
            [
                {
                    "id": "intelligence-stop",
                    "event": "stop",
                    "group": "stop",
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.intelligence_stop",
                }
            ],
        )
        marker = self.sess_dir / ".intelligence-last-check"

        # 1. Claude Code: exit 2 + [INTEL] on stderr
        marker.unlink()
        rc_cc, out_cc, err_cc = _run_dispatch(
            harness="claude-code",
            native_event="Stop",
            payload={"session_id": self.sid, "cwd": str(self.repo), "transcript_path": ""},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cc, 2)
        self.assertEqual(out_cc, "")
        self.assertIn("[INTEL]", err_cc)
        self.assertIn("D-WIN1: Use contextlib.closing", err_cc)

        # 2. Antigravity: exit 0 + {"decision":"continue","reason":"[INTEL]..."}
        marker.unlink()
        rc_agy, out_agy, err_agy = _run_dispatch(
            harness="antigravity",
            native_event="Stop",
            payload={"conversationId": self.sid, "workspacePaths": [str(self.repo)], "transcriptPath": str(agy_tx)},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_agy, 0)
        self.assertEqual(err_agy, "")
        parsed_agy = json.loads(out_agy)
        self.assertEqual(parsed_agy["decision"], "continue")
        self.assertIn("[INTEL]", parsed_agy["reason"])

        # 3. Cursor: exit 0 + {"followup_message":"[INTEL]..."}
        marker.unlink()
        rc_cur, out_cur, err_cur = _run_dispatch(
            harness="cursor",
            native_event="stop",
            payload={"conversation_id": self.sid, "workspace_roots": [str(self.repo)]},
            hooks_root=self.hooks_root,
            home_dir=self.home,
        )
        self.assertEqual(rc_cur, 0)
        self.assertEqual(err_cur, "")
        parsed_cur = json.loads(out_cur)
        self.assertIn("[INTEL]", parsed_cur["followup_message"])

    def test_intelligence_stop_graceful_on_missing_or_corrupt_db(self) -> None:
        """Missing or corrupt DB and transcript never crash intelligence_stop."""
        ev = CanonicalEvent(
            harness="claude-code",
            event="stop",
            session_id=self.sid,
            cwd=str(self.repo),
            transcript_path=str(self.tmp_path / "missing.jsonl"),
        )
        v_miss = intelligence_stop.evaluate(ev, self._ctx("claude-code", ev), {})
        self.assertEqual(v_miss.action, "allow")
        self.assertEqual(v_miss.reason, "")

        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self.db_path.write_bytes(b"corrupt-db-bytes")
        marker = self.sess_dir / ".intelligence-last-check"
        if marker.exists():
            marker.unlink()
        v_corrupt = intelligence_stop.evaluate(ev, self._ctx("claude-code", ev), {})
        self.assertEqual(v_corrupt.action, "allow")
        self.assertTrue(v_corrupt.log_lines)
        self.assertFalse(marker.exists(), "marker must not advance when DB read fails")


class ToolOpsSessionAuditTests(unittest.TestCase):
    """Tests for registry-driven tool_ops_session_audit.py (PR #205 filter, clean non-git CWD, O4)."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self._tmp.name)
        self.home = self.tmp_path / "home"
        self.home.mkdir()
        self.repo = self.tmp_path / "repo"
        _make_git_repo(self.repo)
        self.sid = "audit-sess-0001"
        self.sess_dir = self.repo / ".scratch" / f"session-{self.sid}"
        self.sess_dir.mkdir(parents=True)
        (self.repo / ".scratch" / ".current-session").write_text(
            str(self.sess_dir) + "\n",
            encoding="utf-8",
            newline="\n",
        )
        self.hooks_root = self.tmp_path / "hooks"
        self.hooks_root.mkdir()
        # Create a thin dispatch.py wrapper inside fixture hooks_root that delegates to real dispatch.py
        (self.hooks_root / "dispatch.py").write_text(
            "import sys\n"
            f"sys.path.insert(0, {str(HOOKS_DIR)!r})\n"
            "import dispatch\n"
            "sys.exit(dispatch.main())\n",
            encoding="utf-8",
            newline="\n",
        )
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
                },
                {
                    "id": "standing-order-guard",
                    "event": "pre_tool_use",
                    "group": "guards",
                    "capabilities": ["shell"],
                    "harnesses": ["*"],
                    "runner": "python",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "mode": "enforce",
                },
            ],
        )

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _ctx(self, harness: str = "claude-code", ev: CanonicalEvent | None = None):
        return build_runtime_context(
            harness,
            hooks_root=self.hooks_root,
            cwd=self.repo,
            event=ev,
            env={"HOME": str(self.home), "USERPROFILE": str(self.home)},
        )

    def _write_registry(self, data: dict[str, Any]) -> Path:
        reg_path = self.home / ".aitools" / "registries" / "tool-ops.json"
        reg_path.parent.mkdir(parents=True, exist_ok=True)
        reg_path.write_text(json.dumps(data, indent=2), encoding="utf-8", newline="\n")
        return reg_path

    def test_tool_ops_session_audit_skips_child_session_end(self) -> None:
        """PR #205: skips Grok child SessionEnd (subagent_context_type != '') with zero side effects."""
        self._write_registry({"tools": {"claude-code": {"verifications": []}}})
        ev_child = CanonicalEvent(
            harness="grok-tui",
            event="session_end",
            session_id="child-audit-1",
            cwd=str(self.repo),
            subagent_context_type="general-purpose",
        )
        v = tool_ops_session_audit.evaluate(ev_child, self._ctx("grok-tui", ev_child), {})
        self.assertEqual(v.hook_id, "tool-ops-session-audit")
        self.assertEqual(v.action, "allow")
        self.assertEqual(v.log_lines, [])
        self.assertFalse((self.home / ".aitools" / "logs" / "tool-ops-audit.jsonl").exists())

    def test_tool_ops_session_audit_verifications_clean_cwd_no_fake_hook_block_and_o4_log(self) -> None:
        """Runs registry verifications against dispatch.py from non-git CWD, writes zero fake hook_block
        events into repo events.jsonl, and logs pass/fail audit entries to ~/.aitools/logs/tool-ops-audit.jsonl (O4)."""
        self._write_registry(
            {
                "tools": {
                    "claude-code": {
                        "verifications": [
                            {
                                "type": "mock-json-pipe",
                                "target": "block-claude-code-guide.sh",
                                "cases": [
                                    {
                                        "input": {
                                            "tool_name": "Agent",
                                            "tool_input": {"subagent_type": "claude-code-guide"},
                                        },
                                        "expectExit": 0,
                                        "expectStdout": "permissionDecision.*deny",
                                    },
                                    {
                                        "input": {
                                            "tool_name": "Agent",
                                            "tool_input": {"subagent_type": "general-purpose"},
                                        },
                                        "expectExit": 0,
                                        "expectStdout": None,
                                    },
                                ],
                            },
                            {
                                "type": "isolated-canary-turn",
                                "target": "non-probe-entry",
                                "cases": [{"input": "manual"}],
                            },
                        ]
                    }
                }
            }
        )

        ev = CanonicalEvent(
            harness="claude-code",
            event="session_end",
            session_id=self.sid,
            cwd=str(self.repo),
        )
        orig_cwd = os.getcwd()
        try:
            os.chdir(self.repo)
            with mock.patch.dict(os.environ, {"CLAUDE_PROJECT_DIR": str(self.repo)}):
                v = tool_ops_session_audit.evaluate(ev, self._ctx("claude-code", ev), {})
        finally:
            os.chdir(orig_cwd)

        self.assertEqual(v.hook_id, "tool-ops-session-audit")
        self.assertEqual(v.action, "allow")

        audit_log = self.home / ".aitools" / "logs" / "tool-ops-audit.jsonl"
        self.assertTrue(audit_log.is_file(), "O4: audit log must live in ~/.aitools/logs/tool-ops-audit.jsonl")
        self.assertFalse((self.home / ".claude" / "hooks" / "logs" / "tool-ops-audit.jsonl").exists())

        records = [json.loads(line) for line in audit_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(len(records), 1)
        rec = records[0]
        self.assertTrue(rec["timestamp"].endswith("Z"))
        self.assertEqual(rec["harness"], "claude-code")
        self.assertEqual(rec["session_id"], self.sid)
        self.assertEqual(rec["test_pass"], 2)
        self.assertEqual(rec["test_fail"], 0)
        self.assertEqual(rec["test_skip"], 1)

        # Synthetic probes MUST NOT write fake hook_block events to repo events.jsonl
        events_file = self.sess_dir / "events.jsonl"
        if events_file.exists():
            self.assertNotIn('"hook_block"', events_file.read_text(encoding="utf-8"))

        # Control proof: running the same probe directly inside the repo DOES emit hook_block
        proc_ctrl = subprocess.run(
            [
                sys.executable,
                str(self.hooks_root / "dispatch.py"),
                "--harness",
                "claude-code",
                "--event",
                "PreToolUse",
                "--hook",
                "blocked-subagent-guard",
                "--hooks-root",
                str(self.hooks_root),
            ],
            input=json.dumps(
                {"cwd": str(self.repo), "tool_name": "Agent", "tool_input": {"subagent_type": "claude-code-guide"}}
            ).encode("utf-8"),
            cwd=str(self.repo),
            env={**os.environ, "HOME": str(self.home), "USERPROFILE": str(self.home)},
            capture_output=True,
            check=False,
        )
        self.assertEqual(proc_ctrl.returncode, 0)
        self.assertTrue(events_file.is_file())
        self.assertIn('"hook_block"', events_file.read_text(encoding="utf-8"))

        # Probe failure case recorded accurately as test_fail=1
        self._write_registry(
            {
                "tools": {
                    "claude-code": {
                        "verifications": [
                            {
                                "type": "mock-json-pipe",
                                "target": "blocked-subagent-guard",
                                "cases": [
                                    {
                                        "input": {
                                            "tool_name": "Agent",
                                            "tool_input": {"subagent_type": "general-purpose"},
                                        },
                                        "expectExit": 2,
                                        "expectStdout": "MUST_NOT_MATCH",
                                    }
                                ],
                            }
                        ]
                    }
                }
            }
        )
        tool_ops_session_audit.evaluate(ev, self._ctx("claude-code", ev), {})
        records2 = [json.loads(line) for line in audit_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(len(records2), 2)
        self.assertEqual(records2[1]["test_pass"], 0)
        self.assertEqual(records2[1]["test_fail"], 1)

    def test_tool_ops_session_audit_missing_corrupt_registry_and_grok_mapping(self) -> None:
        """Handles missing/corrupt registry safely (never falls back to repo checkout) and maps grok-tui -> grok-build."""
        # Plant repo-local registries/tool-ops.json (must NOT be read; deployed copy only!)
        repo_reg = self.repo / "registries" / "tool-ops.json"
        repo_reg.parent.mkdir(parents=True, exist_ok=True)
        repo_reg.write_text(json.dumps({"tools": {"claude-code": {"verifications": []}}}), encoding="utf-8")

        ev = CanonicalEvent(harness="claude-code", event="session_end", session_id=self.sid, cwd=str(self.repo))
        v_miss = tool_ops_session_audit.evaluate(ev, self._ctx("claude-code", ev), {})
        self.assertEqual(v_miss.action, "allow")
        self.assertTrue(v_miss.log_lines)
        self.assertFalse((self.home / ".aitools" / "logs" / "tool-ops-audit.jsonl").exists())

        # Corrupt deployed registry JSON
        reg_path = self.home / ".aitools" / "registries" / "tool-ops.json"
        reg_path.parent.mkdir(parents=True, exist_ok=True)
        reg_path.write_text("{corrupt json!!!", encoding="utf-8")
        v_corrupt = tool_ops_session_audit.evaluate(ev, self._ctx("claude-code", ev), {})
        self.assertEqual(v_corrupt.action, "allow")
        self.assertTrue(v_corrupt.log_lines)
        self.assertFalse((self.home / ".aitools" / "logs" / "tool-ops-audit.jsonl").exists())

        # grok-tui harness maps to tools["grok-build"]
        self._write_registry(
            {
                "tools": {
                    "grok-build": {
                        "verifications": [
                            {
                                "type": "mock-json-pipe",
                                "target": "standing-order-guard.sh",
                                "harness": "claude-code",
                                "cases": [
                                    {
                                        "input": {"tool_name": "Bash", "tool_input": {"command": "git status"}},
                                        "expectExit": 0,
                                        "expectStdout": None,
                                    },
                                    {
                                        "input": {"tool_name": "Bash", "tool_input": {"command": "git status && git log"}},
                                        "expectExit": 2,
                                        "expectStderr": "&&",
                                    },
                                ],
                            }
                        ]
                    }
                }
            }
        )
        ev_grok = CanonicalEvent(harness="grok-tui", event="session_end", session_id="grok-s1", cwd=str(self.repo))
        v_grok = tool_ops_session_audit.evaluate(ev_grok, self._ctx("grok-tui", ev_grok), {})
        self.assertEqual(v_grok.action, "allow")
        audit_log = self.home / ".aitools" / "logs" / "tool-ops-audit.jsonl"
        rec = json.loads(audit_log.read_text(encoding="utf-8").splitlines()[-1])
        self.assertEqual(rec["harness"], "grok-tui")
        self.assertEqual(rec["tool_key"], "grok-build")
        self.assertEqual(rec["test_pass"], 2)
        self.assertEqual(rec["test_fail"], 0)

    def test_tool_ops_session_audit_live_registry_regression(self) -> None:
        """Isolated-HOME regression test running tool_ops_session_audit against the repo's live
        registries/tool-ops.json and staged shared/hooks/ so verification-case drift fails PRs."""
        live_registry = REPO_ROOT / "registries" / "tool-ops.json"
        self.assertTrue(live_registry.is_file(), f"Missing live registry: {live_registry}")

        with tempfile.TemporaryDirectory(prefix="ait-live-audit-") as tmp_dir:
            iso_root = Path(tmp_dir).resolve()
            iso_home = iso_root / "home"
            iso_tmp = iso_root / "tmp"
            iso_cwd = iso_root / "cwd"
            iso_reg = iso_home / ".aitools" / "registries" / "tool-ops.json"
            iso_hooks = iso_home / ".aitools" / "hooks"
            iso_logs = iso_home / ".aitools" / "logs"

            for d in (iso_home, iso_tmp, iso_cwd, iso_reg.parent, iso_hooks, iso_logs):
                d.mkdir(parents=True, exist_ok=True)

            shutil.copy2(live_registry, iso_reg)
            shutil.copy2(HOOKS_DIR / "dispatch.py", iso_hooks / "dispatch.py")
            shutil.copy2(HOOKS_DIR / "hooks-manifest.json", iso_hooks / "hooks-manifest.json")
            shutil.copytree(
                HOOKS_DIR / "ait_hooks",
                iso_hooks / "ait_hooks",
                ignore=shutil.ignore_patterns("__pycache__", "*.pyc"),
            )
            if (HOOKS_DIR / "legacy").is_dir():
                shutil.copytree(HOOKS_DIR / "legacy", iso_hooks / "legacy")

            iso_env = {
                "HOME": str(iso_home),
                "USERPROFILE": str(iso_home),
                "TMPDIR": str(iso_tmp),
                "TEMP": str(iso_tmp),
                "TMP": str(iso_tmp),
                # D-DEL17 model policy (delegation-duty-guard): the alias pin the policy expects
                "ANTHROPIC_DEFAULT_OPUS_MODEL": "claude-opus-5-5",
            }
            ev = CanonicalEvent(
                harness="claude-code",
                event="session_end",
                session_id="live-reg-audit-0001",
                cwd=str(iso_cwd),
            )
            ctx = build_runtime_context(
                "claude-code",
                hooks_root=iso_hooks,
                cwd=iso_cwd,
                event=ev,
                env=iso_env,
            )
            with mock.patch.dict(os.environ, iso_env):
                v = tool_ops_session_audit.evaluate(ev, ctx, {"env": iso_env})

            self.assertEqual(v.hook_id, "tool-ops-session-audit")
            self.assertEqual(v.action, "allow")

            audit_log = iso_logs / "tool-ops-audit.jsonl"
            self.assertTrue(
                audit_log.is_file(),
                f"Expected audit log at {audit_log}; hook log_lines={v.log_lines!r}",
            )
            records = [
                json.loads(line)
                for line in audit_log.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            self.assertEqual(len(records), 1)
            rec = records[0]
            self.assertGreater(
                rec["test_pass"],
                0,
                f"Expected at least one passing live tool-ops verification probe: {rec!r}; logs={v.log_lines!r}",
            )
            self.assertEqual(
                rec["test_fail"],
                0,
                f"Live registries/tool-ops.json verification probe(s) failed: {rec!r}; logs={v.log_lines!r}",
            )
            self.assertEqual(
                rec["drift_count"],
                0,
                f"Live registries/tool-ops.json verification drift detected: {rec!r}; logs={v.log_lines!r}",
            )


if __name__ == "__main__":
    unittest.main()
