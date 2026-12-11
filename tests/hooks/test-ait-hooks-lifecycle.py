#!/usr/bin/env python3
"""test-ait-hooks-lifecycle.py -- TDD unit & E2E tests for Tasks 9 & 10 lifecycle hooks.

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
    compaction_handoff,
    dashboard_serve,
    harness_db_sessionend,
    harvest_session,
    session_archive,
    session_catchup,
    session_start_init,
)
from ait_hooks.ir import CanonicalEvent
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

        # 3. Antigravity Stop with fully_idle=True -> process-events ONLY in event.cwd's git root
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
        calls = [json.loads(line) for line in calls_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(calls, [{"argv": ["process-events", "--session", sid], "cwd": str(self.repo.resolve())}])


if __name__ == "__main__":
    unittest.main()
