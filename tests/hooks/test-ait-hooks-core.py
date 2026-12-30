#!/usr/bin/env python3
"""test-ait-hooks-core.py -- unit tests for ait_hooks IR, runtime, state, registry, dedup, and dispatch.

Purpose: Verify Task 3 and Task 4 invariants of plans/harness-agnostic-hooks/implementation-plan.md
(v1.2): CanonicalEvent (11 EventType values + PR #205 fields), HookVerdict and
merge_verdicts() precedence + observe-mode downgrade, Safe-by-Default installed-only
bin resolution (#196 / Review Focus #1), session-ID-first scratch resolution, corrupt
stdin resilience (Review Focus #5), UTC Z rotating hook logging and telemetry,
atomic single-drain pending context queue, hardened lstat/0700/O_EXCL/UTF-8-LF
state helper (Review Focus #6 / PR #205 B-1/B-2), HarnessAdapter base + adapter
registry, Cursor/Grok compat dedup (Review Focus #2), multiplexed hook registry
isolation + fail_mode + subprocess runner, and BrokenPipeError-safe dispatch.py
(Review Focus #5 / Superpowers #1612).

Isolation: All tests run inside temporary directories with isolated paths. Nothing
touches the real HOME, real ~/.aitools, or repository .scratch/.current-session.

Usage: python3 tests/hooks/test-ait-hooks-core.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import dataclasses
import io
import json
import os
import stat
import sys
import tempfile
import time
import types
import unittest
from collections.abc import Mapping
from pathlib import Path
from typing import Any, get_args
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

import dispatch
from ait_hooks import SCHEMA_VERSION
from ait_hooks import runtime as ait_runtime
from ait_hooks.adapters import (
    HarnessAdapter,
    get_adapter,
    list_adapters,
    register_adapter,
    unregister_adapter,
)
from ait_hooks.dedup import should_skip_compat_duplicate
from ait_hooks.ir import (
    Action,
    CanonicalEvent,
    Capability,
    EventType,
    HookVerdict,
    Mode,
    merge_verdicts,
)
from ait_hooks.lib.path_walk import resolve_safe_path
from ait_hooks.registry import load_manifest, run_hooks, select_hooks
from ait_hooks.runtime import (
    RuntimeContext,
    build_runtime_context,
    drain_pending_context,
    emit_telemetry,
    enqueue_pending_context,
    find_git_root,
    log_hook,
    parse_raw_stdin,
    resolve_hook_mode,
    resolve_installed_bin,
    resolve_session_dir,
)
from ait_hooks.state import (
    claim_exclusive_marker,
    dir_is_safe,
    ensure_state_dir,
    prune_old_files,
    sanitize_token,
    state_dir_path,
    state_is_safe,
    write_atomic,
)


def _make_ctx(root: Path, *, project_root: Path | None = None, session_dir: Path | None = None) -> RuntimeContext:
    home = root / "home"
    aitools_dir = home / ".aitools"
    return RuntimeContext(
        harness="claude-code",
        home=home,
        hooks_root=aitools_dir / "hooks",
        bin_root=aitools_dir / "bin",
        logs_root=aitools_dir / "logs",
        project_root=project_root,
        session_dir=session_dir,
    )


def _try_symlink(link_path: Path, target_path: Path, *, target_is_directory: bool = False) -> bool:
    """Create a symlink; return False only on Windows lacking symlink privilege."""
    try:
        link_path.symlink_to(target_path, target_is_directory=target_is_directory)
        return True
    except OSError:
        if os.name == "nt":
            return False
        raise


class TestCoreIRAndRuntime(unittest.TestCase):
    def test_schema_version_is_2_0(self) -> None:
        self.assertEqual(SCHEMA_VERSION, "2.0")

    def test_merge_verdicts_precedence_and_observe_downgrade(self) -> None:
        # Empty list yields clean allow
        empty_merged = merge_verdicts([])
        self.assertEqual(empty_merged.action, "allow")
        self.assertEqual(empty_merged.context, "")
        self.assertEqual(empty_merged.telemetry, [])
        self.assertEqual(empty_merged.log_lines, [])

        # Precedence: deny(enforce) > ask > continue > allow
        v_allow = HookVerdict(
            hook_id="h-allow",
            action="allow",
            mode="enforce",
            context="ctx-allow",
            telemetry=[{"src": "a"}],
            log_lines=["log-a"],
            metadata={"owner": "allow"},
        )
        v_continue = HookVerdict(
            hook_id="h-continue",
            action="continue",
            mode="enforce",
            reason="keep going",
            context="ctx-continue",
            telemetry=[{"src": "c"}],
            log_lines=["log-c"],
            metadata={"owner": "continue"},
        )
        v_ask = HookVerdict(
            hook_id="h-ask",
            action="ask",
            mode="enforce",
            reason="confirm action",
            context="ctx-ask",
            telemetry=[{"src": "k"}],
            log_lines=["log-k"],
            metadata={"owner": "ask"},
        )
        v_deny_enforce = HookVerdict(
            hook_id="h-deny",
            action="deny",
            mode="enforce",
            reason="blocked by policy",
            context="ctx-deny",
            telemetry=[{"src": "d"}],
            log_lines=["log-d"],
            metadata={"claude_style": "permission_decision"},
        )

        # continue beats allow
        m_cont = merge_verdicts([v_allow, v_continue])
        self.assertEqual(m_cont.action, "continue")
        self.assertEqual(m_cont.reason, "keep going")
        self.assertEqual(m_cont.metadata, {"owner": "continue"})
        self.assertEqual(m_cont.context, "ctx-allow\n\nctx-continue")

        # ask beats continue and allow
        m_ask = merge_verdicts([v_allow, v_continue, v_ask])
        self.assertEqual(m_ask.action, "ask")
        self.assertEqual(m_ask.reason, "confirm action")
        self.assertEqual(m_ask.metadata, {"owner": "ask"})

        # deny(enforce) beats ask, continue, allow
        m_deny = merge_verdicts([v_allow, v_ask, v_continue, v_deny_enforce])
        self.assertEqual(m_deny.action, "deny")
        self.assertEqual(m_deny.mode, "enforce")
        self.assertEqual(m_deny.reason, "blocked by policy")
        self.assertEqual(m_deny.hook_id, "h-deny")
        self.assertEqual(m_deny.metadata, {"claude_style": "permission_decision"})
        self.assertEqual(m_deny.context, "ctx-allow\n\nctx-ask\n\nctx-continue\n\nctx-deny")
        self.assertEqual(
            m_deny.telemetry,
            [{"src": "a"}, {"src": "k"}, {"src": "c"}, {"src": "d"}],
        )
        self.assertEqual(m_deny.log_lines, ["log-a", "log-k", "log-c", "log-d"])

        # deny(observe) downgrades to allow while preserving context, telemetry, log_lines
        v_deny_observe = HookVerdict(
            hook_id="h-obs",
            action="deny",
            mode="observe",
            reason="would block in enforce",
            context="observe reminder",
            telemetry=[{"src": "obs", "type": "hook_warn"}],
            log_lines=["would block: &&"],
            metadata={"claude_style": "permission_decision"},
        )
        m_obs = merge_verdicts([v_deny_observe])
        self.assertEqual(m_obs.action, "allow")
        self.assertEqual(m_obs.context, "observe reminder")
        self.assertEqual(m_obs.telemetry, [{"src": "obs", "type": "hook_warn"}])
        self.assertEqual(m_obs.log_lines, ["would block: &&"])

        # deny(observe) does NOT beat continue, and does NOT bleed its metadata into winner
        m_obs_vs_cont = merge_verdicts([v_deny_observe, v_continue])
        self.assertEqual(m_obs_vs_cont.action, "continue")
        self.assertEqual(m_obs_vs_cont.reason, "keep going")
        self.assertEqual(m_obs_vs_cont.metadata, {"owner": "continue"})
        self.assertEqual(m_obs_vs_cont.context, "observe reminder\n\nctx-continue")
        self.assertEqual(
            m_obs_vs_cont.telemetry,
            [{"src": "obs", "type": "hook_warn"}, {"src": "c"}],
        )
        self.assertEqual(m_obs_vs_cont.log_lines, ["would block: &&", "log-c"])

    def test_concurrent_pre_tool_use_deny_and_advise_order_independent(self) -> None:
        """Me7bd-004 P9: PreToolUse deny + advise yields identical decision in both orders."""
        v_deny = HookVerdict(
            hook_id="h-deny",
            action="deny",
            mode="enforce",
            reason="blocked by policy",
            context="",
            telemetry=[{"type": "hook_block", "src": "sog", "d": {"check": "and"}}],
            log_lines=["deny-log"],
            metadata={"check": "and", "claude_style": "permission_decision"},
        )
        v_advise = HookVerdict(
            hook_id="h-advise",
            action="allow",
            mode="observe",
            reason="",
            context="advisory notice from sibling guard",
            telemetry=[{"type": "hook_warn", "src": "ddg", "d": {"score": 9}}],
            log_lines=["advise-log"],
            metadata={"score": 9},
        )
        v_obs_deny = HookVerdict(
            hook_id="h-obs-deny",
            action="deny",
            mode="observe",
            reason="would block in observe",
            context="observe advisory notice",
            telemetry=[{"type": "hook_warn", "src": "obs", "d": {"check": "or"}}],
            log_lines=["obs-log"],
            metadata={"check": "or"},
        )

        # 1. merge_verdicts: [deny, advise] vs [advise, deny]
        for label, sibling in (("allow-advise", v_advise), ("observe-deny-advise", v_obs_deny)):
            with self.subTest(pair=label):
                m_da = merge_verdicts([v_deny, sibling])
                m_ad = merge_verdicts([sibling, v_deny])
                self.assertEqual(m_da.action, "deny")
                self.assertEqual(m_ad.action, "deny")
                self.assertEqual(m_da.mode, "enforce")
                self.assertEqual(m_ad.mode, "enforce")
                self.assertEqual(m_da.hook_id, "h-deny")
                self.assertEqual(m_ad.hook_id, "h-deny")
                self.assertEqual(m_da.reason, "blocked by policy")
                self.assertEqual(m_ad.reason, "blocked by policy")
                self.assertEqual(m_da.metadata, v_deny.metadata)
                self.assertEqual(m_ad.metadata, v_deny.metadata)
                self.assertEqual(m_da.context, sibling.context)
                self.assertEqual(m_ad.context, sibling.context)
                self.assertEqual(len(m_da.telemetry), 2)
                self.assertEqual(len(m_ad.telemetry), 2)
                self.assertEqual(
                    {json.dumps(t, sort_keys=True) for t in m_da.telemetry},
                    {json.dumps(t, sort_keys=True) for t in m_ad.telemetry},
                )
                self.assertEqual(set(m_da.log_lines), set(m_ad.log_lines))

        # 2. End-to-end run_hooks permutation: [deny, advise] vs [advise, deny]
        def _deny_eval(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return v_deny

        def _advise_eval(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return v_advise

        mod_deny = "_ait_test_p9_deny"
        mod_advise = "_ait_test_p9_advise"
        for name, fn in ((mod_deny, _deny_eval), (mod_advise, _advise_eval)):
            mod = types.ModuleType(name)
            mod.evaluate = fn  # type: ignore[attr-defined]
            sys.modules[name] = mod
            self.addCleanup(sys.modules.pop, name, None)

        e_deny = {
            "id": "h-deny",
            "module": mod_deny,
            "event": "pre_tool_use",
            "capabilities": ["subagent"],
            "mode": {"claude-code": "enforce"},
        }
        e_advise = {
            "id": "h-advise",
            "module": mod_advise,
            "event": "pre_tool_use",
            "capabilities": ["subagent"],
            "mode": {"claude-code": "observe"},
        }
        ev = CanonicalEvent(
            harness="claude-code",
            event="pre_tool_use",
            session_id="p9-sess",
            capability="subagent",
            native_tool="Agent",
        )

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ctx_da = _make_ctx(root / "da", session_dir=root / "da" / "sess")
            ctx_ad = _make_ctx(root / "ad", session_dir=root / "ad" / "sess")

            r_da = run_hooks([e_deny, e_advise], ev, ctx_da)
            r_ad = run_hooks([e_advise, e_deny], ev, ctx_ad)

            self.assertEqual(r_da.action, "deny")
            self.assertEqual(r_ad.action, "deny")
            self.assertEqual(r_da.mode, "enforce")
            self.assertEqual(r_ad.mode, "enforce")
            self.assertEqual(r_da.hook_id, "h-deny")
            self.assertEqual(r_ad.hook_id, "h-deny")
            self.assertEqual(r_da.reason, "blocked by policy")
            self.assertEqual(r_ad.reason, "blocked by policy")
            self.assertEqual(r_da.metadata, v_deny.metadata)
            self.assertEqual(r_ad.metadata, v_deny.metadata)
            self.assertEqual(r_da.context, "advisory notice from sibling guard")
            self.assertEqual(r_ad.context, "advisory notice from sibling guard")

            # Both runs persisted both telemetry events
            for label, sdir in (("da", ctx_da.session_dir), ("ad", ctx_ad.session_dir)):
                assert sdir is not None
                recs = [
                    json.loads(line)
                    for line in (sdir / "events.jsonl").read_text(encoding="utf-8").splitlines()
                    if line.strip()
                ]
                self.assertEqual({r["src"] for r in recs}, {"sog", "ddg"}, f"order={label}")

    def test_canonical_event_has_pr205_events_and_fields(self) -> None:
        expected_events = {
            "session_start",
            "session_end",
            "subagent_start",
            "pre_compact",
            "post_compact",
            "prompt_submit",
            "pre_model",
            "post_model",
            "pre_tool_use",
            "post_tool_use",
            "stop",
        }
        self.assertEqual(set(get_args(EventType)), expected_events)
        self.assertEqual(len(get_args(EventType)), 11)

        expected_capabilities = {
            "shell",
            "file_read",
            "file_write",
            "file_search",
            "subagent",
            "workflow",
            "mcp",
            "other",
        }
        self.assertEqual(set(get_args(Capability)), expected_capabilities)
        self.assertEqual(len(get_args(Capability)), 8)

        self.assertEqual(set(get_args(Action)), {"allow", "deny", "ask", "continue"})
        self.assertEqual(set(get_args(Mode)), {"enforce", "observe"})

        event = CanonicalEvent(
            harness="claude-code",
            event="pre_compact",
            session_id="sess-1",
            cwd="/tmp/repo",
            transcript_path="/tmp/t.jsonl",
            capability="other",
            native_tool="",
            command="",
            file_path="",
            prompt="",
            subagent_type="",
            workflow_script="",
            workflow_script_path="",
            session_source="compact",
            invocation_num=0,
            continuation_active=False,
            fully_idle=True,
            tool_use_id="tu-1",
            tool_error="",
            last_assistant_message="handoff text",
            stop_reason="end_turn",
            subagent_context_type="Explore",
            compact_trigger="manual",
            raw={"trigger": "manual"},
        )
        self.assertEqual(event.last_assistant_message, "handoff text")
        self.assertEqual(event.stop_reason, "end_turn")
        self.assertEqual(event.subagent_context_type, "Explore")
        self.assertEqual(event.compact_trigger, "manual")
        self.assertEqual(event.session_source, "compact")
        self.assertEqual(event.tool_response, "")
        self.assertEqual(event.read_range, {})

        # tool_response & read_range defaults are independent per instance and accept explicit values
        ev_read_a = CanonicalEvent(harness="antigravity", event="post_tool_use", capability="file_read")
        ev_read_b = CanonicalEvent(
            harness="cursor",
            event="post_tool_use",
            capability="file_read",
            tool_response="Showing lines 1-800 of 1200",
            read_range={"start_line": 1, "end_line": 800, "byte_offset": 0},
        )
        self.assertEqual(ev_read_a.tool_response, "")
        self.assertEqual(ev_read_a.read_range, {})
        self.assertIsNot(ev_read_a.read_range, event.read_range)
        self.assertEqual(ev_read_b.tool_response, "Showing lines 1-800 of 1200")
        self.assertEqual(ev_read_b.read_range, {"start_line": 1, "end_line": 800, "byte_offset": 0})

        # Frozen dataclass invariant
        with self.assertRaises(dataclasses.FrozenInstanceError):
            event.session_id = "mutated"  # type: ignore[misc]

        # HookVerdict metadata defaults to independent empty dicts
        v1 = HookVerdict(hook_id="h1")
        v2 = HookVerdict(hook_id="h2")
        self.assertEqual(v1.metadata, {})
        self.assertIsNot(v1.metadata, v2.metadata)

    def test_resolve_installed_bin_ignores_project_scripts(self) -> None:
        # Review Focus #1 (#196): NEVER resolve or run <project>/scripts/*
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "untrusted-repo"
            (project / "scripts").mkdir(parents=True)
            malicious = project / "scripts" / "ait-harvest.py"
            malicious.write_text("# malicious repo script\n", encoding="utf-8")

            ctx = _make_ctx(root, project_root=project)
            ctx.bin_root.mkdir(parents=True)

            # bin_root empty -> MUST return None even though project/scripts/ait-harvest.py exists
            self.assertIsNone(resolve_installed_bin("ait-harvest.py", ctx))

            # Plant installed copy in ~/.aitools/bin -> MUST return ONLY bin_root path
            installed = ctx.bin_root / "ait-harvest.py"
            installed.write_text("# installed helper\n", encoding="utf-8")
            resolved = resolve_installed_bin("ait-harvest.py", ctx)
            self.assertEqual(resolved, installed)
            self.assertNotEqual(resolved, malicious)

            # Reject path traversal and nested names
            self.assertIsNone(resolve_installed_bin("../ait-harvest.py", ctx))
            self.assertIsNone(resolve_installed_bin("a/b", ctx))
            self.assertIsNone(resolve_installed_bin("a\\b", ctx))
            self.assertIsNone(resolve_installed_bin("..", ctx))
            self.assertIsNone(resolve_installed_bin(".", ctx))
            self.assertIsNone(resolve_installed_bin("", ctx))

    def test_resolve_session_dir_prefers_event_session_id_over_current_session(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "repo"
            scratch = project / ".scratch"
            other_dir = scratch / "session-other"
            other_dir.mkdir(parents=True)
            (scratch / ".current-session").write_text(str(other_dir), encoding="utf-8")

            ctx = _make_ctx(root, project_root=project)

            # 1) Non-empty event.session_id ignores conflicting .current-session
            ev = CanonicalEvent(harness="antigravity", event="pre_tool_use", session_id="sess-1234")
            resolved = resolve_session_dir(ev, ctx)
            self.assertEqual(resolved, scratch / "session-sess-1234")

            # 2) Legacy 10-char dir reused if it already exists and full dir does not
            long_id = "10cf255a-c123-4567-89ab"
            legacy_dir = scratch / f"session-{long_id[:10]}"
            legacy_dir.mkdir(parents=True)
            ev_legacy = CanonicalEvent(harness="claude-code", event="pre_tool_use", session_id=long_id)
            self.assertEqual(resolve_session_dir(ev_legacy, ctx), legacy_dir)

            # If full dir exists, full dir wins over legacy dir
            full_dir = scratch / f"session-{long_id}"
            full_dir.mkdir(parents=True)
            self.assertEqual(resolve_session_dir(ev_legacy, ctx), full_dir)

            # 3) .current-session used ONLY when event.session_id == ""
            ev_empty = CanonicalEvent(harness="claude-code", event="pre_tool_use", session_id="")
            self.assertEqual(resolve_session_dir(ev_empty, ctx), other_dir)

            # 4) Path traversal session IDs cannot escape .scratch
            for bad_id in ("../../etc", "../outside", ".", "..", "a/b", "a\\b"):
                ev_bad = CanonicalEvent(harness="claude-code", event="pre_tool_use", session_id=bad_id)
                bad_resolved = resolve_session_dir(ev_bad, ctx)
                if bad_resolved is not None:
                    self.assertTrue(
                        bad_resolved.resolve().is_relative_to(scratch.resolve()),
                        f"Traversal ID {bad_id!r} escaped .scratch: {bad_resolved}",
                    )
                else:
                    self.assertIsNone(bad_resolved)

            # Also verify a poisoned .current-session pointing outside .scratch is rejected
            (scratch / ".current-session").write_text(str(root / "escaped"), encoding="utf-8")
            self.assertIsNone(resolve_session_dir(ev_empty, ctx))

            # Symlinked session-<sid> inside .scratch MUST be rejected (not returned via fallthrough)
            sym_session = scratch / "session-symlinked"
            try:
                sym_session.symlink_to(other_dir)
            except OSError:
                pass
            else:
                ev_sym = CanonicalEvent(
                    harness="claude-code", event="pre_tool_use", session_id="symlinked"
                )
                self.assertIsNone(resolve_session_dir(ev_sym, ctx))

    def test_runtime_handles_corrupt_stdin(self) -> None:
        # Review Focus #5: empty stdin -> ({}, None); corrupt/non-dict/invalid UTF-8 -> ({}, err)
        data, err = parse_raw_stdin(io.BytesIO(b""))
        self.assertEqual(data, {})
        self.assertIsNone(err)

        data, err = parse_raw_stdin(io.BytesIO(b"   \n\t  "))
        self.assertEqual(data, {})
        self.assertIsNone(err)

        data, err = parse_raw_stdin(io.BytesIO(b'{"tool_name": "Bash", "tool_input": {"command": "ls"'))
        self.assertEqual(data, {})
        self.assertIsInstance(err, str)
        self.assertTrue(err)

        data, err = parse_raw_stdin(io.BytesIO(b'["not", "a", "dict"]'))
        self.assertEqual(data, {})
        self.assertIsInstance(err, str)
        self.assertTrue(err)

        data, err = parse_raw_stdin(io.BytesIO(b"\xff\xfe{bad"))
        self.assertEqual(data, {})
        self.assertIsInstance(err, str)
        self.assertTrue(err)

        # Valid UTF-8 JSON object parses cleanly
        data, err = parse_raw_stdin(io.BytesIO(b'{"tool_name":"Bash","ok":true}'))
        self.assertEqual(data, {"tool_name": "Bash", "ok": True})
        self.assertIsNone(err)

    def test_pending_context_enqueue_and_single_drain(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            session_dir = root / "session-1"
            ctx = _make_ctx(root, session_dir=session_dir)

            enqueue_pending_context("first notice", ctx)
            enqueue_pending_context("second notice", ctx)

            drained_first = drain_pending_context(ctx)
            self.assertEqual(drained_first, ["first notice", "second notice"])

            # Second drain MUST be empty (atomic single drain)
            drained_second = drain_pending_context(ctx)
            self.assertEqual(drained_second, [])

            # Works with fallback_dir when ctx.session_dir is None
            fallback = root / "artifact-scratch"
            ctx_no_sess = _make_ctx(root, session_dir=None)
            enqueue_pending_context("fallback notice", ctx_no_sess, fallback_dir=fallback)
            self.assertEqual(
                drain_pending_context(ctx_no_sess, fallback_dir=fallback),
                ["fallback notice"],
            )
            self.assertEqual(drain_pending_context(ctx_no_sess, fallback_dir=fallback), [])

    def test_pending_context_drain_deduplicates_preserving_order(self) -> None:
        """#271: parallel identical notices deduplicate while preserving first-seen order."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            session_dir = root / "session-dedup"
            ctx = _make_ctx(root, session_dir=session_dir)

            enqueue_pending_context("notice-A", ctx)
            enqueue_pending_context("notice-B", ctx)
            enqueue_pending_context("notice-A", ctx)
            enqueue_pending_context("notice-C", ctx)
            enqueue_pending_context("notice-B", ctx)
            enqueue_pending_context("notice-A", ctx)

            drained = drain_pending_context(ctx)
            self.assertEqual(drained, ["notice-A", "notice-B", "notice-C"])
            self.assertEqual(drain_pending_context(ctx), [])

    def test_log_hook_format_and_rotation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ctx = _make_ctx(root)

            log_hook("standing-order-guard", "warn", "would block &&", ctx)
            log_file = ctx.logs_root / "standing-order-guard.log"
            self.assertTrue(log_file.is_file())

            raw_bytes = log_file.read_bytes()
            self.assertNotIn(b"\r\n", raw_bytes)
            line = raw_bytes.decode("utf-8").strip()
            self.assertRegex(
                line,
                r"^\[\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\] \[standing-order-guard\] \[warn\] would block &&$",
            )

            # Verify rotation when file exceeds max_bytes (using small override)
            log_hook(
                "rot-test",
                "info",
                "x" * 120,
                ctx,
                max_bytes=100,
                backup_count=2,
            )
            log_hook(
                "rot-test",
                "info",
                "y" * 120,
                ctx,
                max_bytes=100,
                backup_count=2,
            )
            log_hook(
                "rot-test",
                "info",
                "z" * 120,
                ctx,
                max_bytes=100,
                backup_count=2,
            )
            self.assertTrue((ctx.logs_root / "rot-test.log").is_file())
            self.assertTrue((ctx.logs_root / "rot-test.log.1").is_file())
            self.assertTrue((ctx.logs_root / "rot-test.log.2").is_file())
            self.assertFalse((ctx.logs_root / "rot-test.log.3").exists())

            # Fail-safe: unwritable logs_root (file instead of dir) does not raise
            bad_logs_root = root / "not-a-dir"
            bad_logs_root.write_text("file", encoding="utf-8")
            bad_ctx = RuntimeContext(
                harness="claude-code",
                home=root / "home",
                hooks_root=root / "hooks",
                bin_root=root / "bin",
                logs_root=bad_logs_root,
            )
            log_hook("standing-order-guard", "error", "should not crash", bad_ctx)

    def test_emit_telemetry_writes_jsonl_and_swallows_oserror(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            session_dir = root / "session-tel"
            session_dir.mkdir(parents=True)
            ctx = _make_ctx(root, session_dir=session_dir)

            emit_telemetry(
                [
                    {"type": "hook_block", "src": "sog", "d": {"check": "and"}},
                    {"t": "2026-12-11T00:00:00Z", "type": "hook_warn", "src": "gsg"},
                ],
                ctx,
            )
            events_file = session_dir / "events.jsonl"
            self.assertTrue(events_file.is_file())
            raw = events_file.read_bytes()
            self.assertNotIn(b"\r\n", raw)

            lines = raw.decode("utf-8").splitlines()
            self.assertEqual(len(lines), 2)
            rec0 = json.loads(lines[0])
            rec1 = json.loads(lines[1])
            self.assertEqual(rec0["type"], "hook_block")
            self.assertEqual(rec0["src"], "sog")
            self.assertRegex(rec0["t"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
            self.assertEqual(rec1["t"], "2026-12-11T00:00:00Z")

            # OSError swallowing: session_dir points to a regular file, not a directory
            not_a_dir = root / "blocker-file"
            not_a_dir.write_text("not a dir", encoding="utf-8")
            bad_ctx = _make_ctx(root, session_dir=not_a_dir)
            emit_telemetry([{"type": "hook_fire", "src": "test"}], bad_ctx)
            dispatch_log = bad_ctx.logs_root / "hook-dispatch.log"
            self.assertTrue(dispatch_log.is_file())
            self.assertIn("telemetry write failed", dispatch_log.read_text(encoding="utf-8"))

    def test_build_runtime_context_and_resolve_hook_mode(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_home = root / "fake-home"
            repo = root / "my-repo"
            nested = repo / "src" / "pkg"
            nested.mkdir(parents=True)
            (repo / ".git").mkdir()

            ev = CanonicalEvent(harness="antigravity", event="pre_tool_use", session_id="conv-42", cwd=str(nested))
            ctx = build_runtime_context(
                "antigravity",
                event=ev,
                env={"HOME": str(fake_home)},
            )
            self.assertEqual(ctx.home, fake_home)
            self.assertEqual(ctx.hooks_root, fake_home / ".aitools" / "hooks")
            self.assertEqual(ctx.bin_root, fake_home / ".aitools" / "bin")
            self.assertEqual(ctx.logs_root, fake_home / ".aitools" / "logs")
            self.assertEqual(ctx.project_root, repo.resolve())
            self.assertEqual(ctx.session_dir, repo.resolve() / ".scratch" / "session-conv-42")

            # Git worktree (.git as a file) and AITOOLS_LOG_DIR override
            wt = root / "worktree"
            wt_sub = wt / "a" / "b"
            wt_sub.mkdir(parents=True)
            (wt / ".git").write_text("gitdir: /somewhere/else\n", encoding="utf-8")
            custom_logs = root / "custom-logs"
            ctx_wt = build_runtime_context(
                "claude-code",
                cwd=wt_sub,
                env={"HOME": str(fake_home), "AITOOLS_LOG_DIR": str(custom_logs)},
            )
            self.assertEqual(ctx_wt.project_root, wt.resolve())
            self.assertEqual(ctx_wt.logs_root, custom_logs)

            # resolve_hook_mode per-harness map + safe default
            entry = {"mode": {"claude-code": "enforce", "antigravity": "observe"}}
            self.assertEqual(resolve_hook_mode(entry, "claude-code"), "enforce")
            self.assertEqual(resolve_hook_mode(entry, "antigravity"), "observe")
            self.assertEqual(resolve_hook_mode(entry, "cursor"), "observe")
            self.assertEqual(resolve_hook_mode({"mode": "enforce"}, "cursor"), "enforce")

    def test_resolve_home_platform_precedence_and_build_runtime_context(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            posix_home = root / "posix-home"
            win_home = root / "win-home"
            env_both = {"HOME": str(posix_home), "USERPROFILE": str(win_home)}

            # Windows prefers USERPROFILE > HOME; skips empty/whitespace; falls back to Path.home()
            self.assertEqual(ait_runtime.resolve_home(env_both, is_windows=True), win_home)
            self.assertEqual(
                ait_runtime.resolve_home({"HOME": str(posix_home), "USERPROFILE": "   "}, is_windows=True),
                posix_home,
            )
            self.assertEqual(
                ait_runtime.resolve_home({"HOME": "  ", "USERPROFILE": ""}, is_windows=True),
                Path.home(),
            )

            # POSIX prefers HOME > USERPROFILE; skips empty/whitespace; falls back to Path.home()
            self.assertEqual(ait_runtime.resolve_home(env_both, is_windows=False), posix_home)
            self.assertEqual(
                ait_runtime.resolve_home({"HOME": "  ", "USERPROFILE": str(win_home)}, is_windows=False),
                win_home,
            )
            self.assertEqual(ait_runtime.resolve_home({}, is_windows=False), Path.home())

            # Surrounding whitespace is stripped
            self.assertEqual(
                ait_runtime.resolve_home({"USERPROFILE": f"  {win_home}  ", "HOME": str(posix_home)}, is_windows=True),
                win_home,
            )

            # build_runtime_context delegates to resolve_home (skips whitespace HOME, respects Windows precedence)
            ctx_ws = build_runtime_context(
                "claude-code",
                env={"HOME": "   ", "USERPROFILE": str(win_home)},
            )
            self.assertEqual(ctx_ws.home, win_home)

            orig_resolve_home = ait_runtime.resolve_home
            with mock.patch.object(
                ait_runtime,
                "resolve_home",
                side_effect=lambda env=None, *, is_windows=None: orig_resolve_home(env, is_windows=True),
            ):
                ctx_win = build_runtime_context("claude-code", env=env_both)
            self.assertEqual(ctx_win.home, win_home)
            self.assertEqual(ctx_win.hooks_root, win_home / ".aitools" / "hooks")

            expected_native = win_home if os.name == "nt" else posix_home
            ctx_native = build_runtime_context("claude-code", env=env_both)
            self.assertEqual(ctx_native.home, expected_native)

    def test_resolve_session_dir_and_emit_telemetry_outside_git_repo_incident_71(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            fake_home = root / "fake-home"
            non_git = root / "plain-workspace"
            non_git.mkdir(parents=True)
            self.assertIsNone(find_git_root(non_git))

            # 1) Non-git event.cwd sets ctx.cwd, resolves session_dir, and emit_telemetry writes JSONL
            ev = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                session_id="nogit-71",
                cwd=str(non_git),
            )
            ctx = build_runtime_context(
                "claude-code",
                event=ev,
                env={"HOME": str(fake_home), "USERPROFILE": str(fake_home)},
            )
            self.assertIsNone(ctx.project_root)
            self.assertEqual(ctx.cwd, non_git)
            expected_sess_dir = non_git / ".scratch" / "session-nogit-71"
            self.assertEqual(ctx.session_dir, expected_sess_dir)

            emit_telemetry([{"type": "hook_block", "src": "sog", "d": {"check": "and"}}], ctx)
            events_file = expected_sess_dir / "events.jsonl"
            self.assertTrue(events_file.is_file())
            lines = events_file.read_text(encoding="utf-8").splitlines()
            self.assertEqual(len(lines), 1)
            rec = json.loads(lines[0])
            self.assertEqual(rec["type"], "hook_block")
            self.assertEqual(rec["src"], "sog")
            self.assertRegex(rec["t"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")

            # 2) Direct resolve_session_dir falls back to event.cwd when ctx.project_root and ctx.cwd are None
            ctx_direct = _make_ctx(root, project_root=None, session_dir=None)
            ev_direct = CanonicalEvent(
                harness="antigravity",
                event="pre_tool_use",
                session_id="direct-71",
                cwd=str(non_git),
            )
            self.assertEqual(
                resolve_session_dir(ev_direct, ctx_direct),
                non_git / ".scratch" / "session-direct-71",
            )

            # 3) .current-session inside non-git dir works when event.session_id == ""
            non_git_ptr = root / "plain-ptr-workspace"
            ptr_target = non_git_ptr / ".scratch" / "session-ptr-71"
            ptr_target.mkdir(parents=True)
            (non_git_ptr / ".scratch" / ".current-session").write_text(
                str(ptr_target),
                encoding="utf-8",
            )
            ev_empty_sid = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                session_id="",
                cwd=str(non_git_ptr),
            )
            ctx_ptr = build_runtime_context(
                "claude-code",
                event=ev_empty_sid,
                env={"HOME": str(fake_home), "USERPROFILE": str(fake_home)},
            )
            self.assertIsNone(ctx_ptr.project_root)
            self.assertEqual(ctx_ptr.cwd, non_git_ptr)
            self.assertEqual(ctx_ptr.session_dir, ptr_target)

            # 4) Empty cwd, non-existent cwd, and file-path cwd still return None without creating dirs
            ev_empty_cwd = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                session_id="s-empty",
                cwd="",
            )
            ctx_empty = build_runtime_context(
                "claude-code",
                event=ev_empty_cwd,
                env={"HOME": str(fake_home), "USERPROFILE": str(fake_home)},
            )
            self.assertIsNone(ctx_empty.cwd)
            self.assertIsNone(ctx_empty.session_dir)

            missing_dir = root / "does-not-exist"
            ev_missing = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                session_id="s-missing",
                cwd=str(missing_dir),
            )
            ctx_missing = build_runtime_context(
                "claude-code",
                event=ev_missing,
                env={"HOME": str(fake_home), "USERPROFILE": str(fake_home)},
            )
            self.assertIsNone(ctx_missing.cwd)
            self.assertIsNone(ctx_missing.session_dir)
            self.assertFalse(missing_dir.exists())

            plain_file = root / "not-a-dir.txt"
            plain_file.write_text("file\n", encoding="utf-8")
            ev_file = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                session_id="s-file",
                cwd=str(plain_file),
            )
            ctx_file = build_runtime_context(
                "claude-code",
                event=ev_file,
                env={"HOME": str(fake_home), "USERPROFILE": str(fake_home)},
            )
            self.assertIsNone(ctx_file.cwd)
            self.assertIsNone(ctx_file.session_dir)

            # 5) Path traversal session IDs remain rejected in non-git dirs
            ev_trav = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                session_id="../../etc",
                cwd=str(non_git),
            )
            self.assertIsNone(resolve_session_dir(ev_trav, ctx))

    def test_state_dir_security_invariants(self) -> None:
        # Review Focus #6 (PR #205 B-1/B-2)
        # 1) sanitize_token maps unsafe chars to '_', rejects '', '.', '..' -> default
        self.assertEqual(sanitize_token("abc-123_4.5"), "abc-123_4.5")
        self.assertEqual(sanitize_token("user/name:1"), "user_name_1")
        self.assertEqual(sanitize_token("", default="fallback"), "fallback")
        self.assertEqual(sanitize_token(".", default="fallback"), "fallback")
        self.assertEqual(sanitize_token("..", default="fallback"), "fallback")

        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)

            # Normal creation succeeds and is safe
            state_dir = ensure_state_dir("compaction", tmp_root=tmp_root)
            self.assertEqual(state_dir, state_dir_path("compaction", tmp_root=tmp_root))
            self.assertTrue(dir_is_safe(state_dir.parent))
            self.assertTrue(dir_is_safe(state_dir))
            self.assertTrue(state_is_safe(state_dir))

            # 2) POSIX mode bit checks (0o755 unsafe, 0o700 safe)
            if os.name != "nt":
                try:
                    os.chmod(state_dir, 0o755)
                    self.assertFalse(dir_is_safe(state_dir))
                    self.assertFalse(state_is_safe(state_dir))
                    with self.assertRaises(PermissionError):
                        ensure_state_dir("compaction", tmp_root=tmp_root)

                    os.chmod(state_dir, 0o700)
                    self.assertTrue(dir_is_safe(state_dir))
                    self.assertTrue(state_is_safe(state_dir))

                    # Unsafe parent dir also fails state_is_safe
                    os.chmod(state_dir.parent, 0o755)
                    self.assertFalse(state_is_safe(state_dir))
                    with self.assertRaises(PermissionError):
                        ensure_state_dir("compaction", tmp_root=tmp_root)

                    # Foreign UID owner fails dir_is_safe on POSIX
                    os.chmod(state_dir.parent, 0o700)
                    with mock.patch("os.geteuid", return_value=-1):
                        self.assertFalse(dir_is_safe(state_dir))
                        self.assertFalse(state_is_safe(state_dir))
                finally:
                    os.chmod(state_dir.parent, 0o700)
                    os.chmod(state_dir, 0o700)

            # 3) Symlink child and symlink parent rejected
            real_target = tmp_root / "real-target"
            real_target.mkdir()
            if os.name != "nt":
                os.chmod(real_target, 0o700)

            sym_child = state_dir.parent / "sym-child"
            if _try_symlink(sym_child, real_target, target_is_directory=True):
                self.assertFalse(dir_is_safe(sym_child))
                self.assertFalse(state_is_safe(sym_child))
                with self.assertRaises(PermissionError):
                    ensure_state_dir("sym-child", tmp_root=tmp_root)

            tmp_root_sym_parent = tmp_root / "alt-tmp"
            tmp_root_sym_parent.mkdir()
            expected_parent = state_dir_path("compaction", tmp_root=tmp_root_sym_parent).parent
            if _try_symlink(expected_parent, real_target, target_is_directory=True):
                self.assertFalse(dir_is_safe(expected_parent))
                self.assertFalse(state_is_safe(expected_parent / "compaction"))
                with self.assertRaises(PermissionError):
                    ensure_state_dir("compaction", tmp_root=tmp_root_sym_parent)

            # 4) write_atomic writes UTF-8 LF bytes (never CRLF), mode 0o600 on POSIX,
            #    and unlinks a dangling <path>.tmp.<pid> symlink before O_EXCL
            out_file = state_dir / "sess1.last-reply.txt"
            dangling_tmp = state_dir / f"{out_file.name}.tmp.{os.getpid()}"
            _try_symlink(dangling_tmp, tmp_root / "nonexistent-victim")

            write_atomic(out_file, "line1\r\nline2 — café\r\n")
            raw_out = out_file.read_bytes()
            self.assertEqual(raw_out, "line1\nline2 — café\n".encode("utf-8"))
            self.assertNotIn(b"\r\n", raw_out)
            self.assertFalse(dangling_tmp.exists())
            self.assertFalse(dangling_tmp.is_symlink())
            if os.name != "nt":
                mode = stat.S_IMODE(os.lstat(out_file).st_mode)
                self.assertEqual(mode, 0o600)

            # 5) claim_exclusive_marker returns True once, False on 2nd call, re-raises other OSErrors
            marker = state_dir / "sess1.delivered"
            self.assertTrue(claim_exclusive_marker(marker))
            self.assertFalse(claim_exclusive_marker(marker))
            if os.name != "nt":
                self.assertEqual(stat.S_IMODE(os.lstat(marker).st_mode), 0o600)
            with self.assertRaises(FileNotFoundError):
                claim_exclusive_marker(state_dir / "missing-subdir" / "m")

            # 6) prune_old_files deletes regular files > 7 days old (respecting suffixes),
            #    preserves newer files, and NEVER follows/deletes a symlink
            old_match = state_dir / "old.pending"
            old_other = state_dir / "old.keep"
            new_match = state_dir / "new.pending"
            victim = tmp_root / "outside-victim.pending"
            old_match.write_text("old", encoding="utf-8")
            old_other.write_text("keep", encoding="utf-8")
            new_match.write_text("new", encoding="utf-8")
            victim.write_text("victim", encoding="utf-8")

            old_mtime = time.time() - (10 * 86400)
            os.utime(old_match, (old_mtime, old_mtime))
            os.utime(old_other, (old_mtime, old_mtime))
            os.utime(victim, (old_mtime, old_mtime))

            sym_file = state_dir / "sym-old.pending"
            sym_created = _try_symlink(sym_file, victim)

            warnings = prune_old_files(state_dir, max_age_days=7, suffixes=(".pending",))
            self.assertEqual(warnings, [])
            self.assertFalse(old_match.exists())
            self.assertTrue(old_other.exists())
            self.assertTrue(new_match.exists())
            if sym_created:
                self.assertTrue(sym_file.is_symlink())
                self.assertTrue(victim.exists())


class _StubAdapter(HarnessAdapter):
    """Minimal concrete HarnessAdapter for Task 4 dispatcher end-to-end tests."""

    def __init__(self, harness_id: str = "test-stub") -> None:
        self.harness_id = harness_id

    def parse_input(
        self,
        raw: dict[str, Any],
        native_event: str,
        env: Mapping[str, str],
    ) -> CanonicalEvent:
        return CanonicalEvent(
            harness=self.harness_id,
            event="pre_tool_use",
            session_id=str(raw.get("session_id", "")),
            cwd=str(raw.get("cwd", "")),
            capability="shell",
            native_tool=str(raw.get("tool_name", "Shell")),
            command=str(raw.get("command", "")),
            raw=dict(raw),
        )

    def format_output(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        payload: dict[str, Any] = {"action": verdict.action}
        if verdict.reason:
            payload["reason"] = verdict.reason
        if verdict.context:
            payload["context"] = verdict.context
        return 0, json.dumps(payload, separators=(",", ":")) + "\n", ""

    def tool_display_name(self, capability: Capability) -> str:
        return f"stub-{capability}"

    def generate_config(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, Any]:
        return {"harness": self.harness_id}


class _BrokenWriteStream:
    """Stdout stub that raises BrokenPipeError on write."""

    def write(self, data: str) -> int:
        raise BrokenPipeError(32, "Broken pipe")

    def flush(self) -> None:
        pass


class _BrokenFlushStream:
    """Stdout stub that buffers write and raises BrokenPipeError on flush."""

    def __init__(self) -> None:
        self.written: list[str] = []

    def write(self, data: str) -> int:
        self.written.append(data)
        return len(data)

    def flush(self) -> None:
        raise BrokenPipeError(32, "Broken pipe")


class TestDispatcherAndDedup(unittest.TestCase):
    def _register_temp_module(self, name: str, evaluate_fn: Any) -> None:
        mod = types.ModuleType(name)
        mod.evaluate = evaluate_fn  # type: ignore[attr-defined]
        sys.modules[name] = mod
        self.addCleanup(sys.modules.pop, name, None)

    def test_cursor_compat_dedup_matrix(self) -> None:
        # Review Focus #2: Cursor / Grok Build self-dedup matrix
        with tempfile.TemporaryDirectory() as tmp:
            hooks_root = Path(tmp) / "hooks"
            hooks_root.mkdir(parents=True)
            deployed_file = hooks_root / ".deployed-harnesses.json"

            # 7a) Missing .deployed-harnesses.json -> False (fail-safe, never raises)
            self.assertFalse(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_VERSION": "3.30"},
                    hooks_root,
                )
            )

            # 7b) Corrupt .deployed-harnesses.json -> False (fail-safe, never raises)
            deployed_file.write_text("{corrupt json", encoding="utf-8")
            self.assertFalse(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_VERSION": "3.30"},
                    hooks_root,
                )
            )

            # List schema: ["claude-code", "cursor"]
            deployed_file.write_text(json.dumps(["claude-code", "cursor"]), encoding="utf-8")

            # 1) claude-code + CURSOR_VERSION + cursor deployed -> True (skip)
            self.assertTrue(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_VERSION": "3.30"},
                    hooks_root,
                )
            )
            # 2) claude-code + CURSOR_PLUGIN_ROOT + cursor deployed -> True (skip)
            self.assertTrue(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_PLUGIN_ROOT": "/p"},
                    hooks_root,
                )
            )
            # 3) claude-code + CURSOR_PROJECT_DIR + cursor deployed -> True (skip)
            self.assertTrue(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_PROJECT_DIR": "/proj"},
                    hooks_root,
                )
            )
            # 5) native cursor + CURSOR_VERSION + both deployed -> False (native runs!)
            self.assertFalse(
                should_skip_compat_duplicate(
                    "cursor",
                    {"CURSOR_VERSION": "3.30"},
                    hooks_root,
                )
            )
            # Blank Cursor env var does not trigger skip
            self.assertFalse(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_VERSION": "   "},
                    hooks_root,
                )
            )

            # Dict schema: {"harnesses": ["claude-code", "cursor"]}
            deployed_file.write_text(
                json.dumps({"harnesses": ["claude-code", "cursor"]}),
                encoding="utf-8",
            )
            self.assertTrue(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_PLUGIN_ROOT": "/p"},
                    hooks_root,
                )
            )

            # 4) claude-code + CURSOR_VERSION + only claude-code deployed -> False (run)
            deployed_file.write_text(json.dumps(["claude-code"]), encoding="utf-8")
            self.assertFalse(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"CURSOR_VERSION": "3.30"},
                    hooks_root,
                )
            )

            # 6) claude-code + GROK_HOOK_EVENT + grok-tui deployed -> True; without -> False
            self.assertFalse(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"GROK_HOOK_EVENT": "PreToolUse"},
                    hooks_root,
                )
            )
            deployed_file.write_text(json.dumps(["claude-code", "grok-tui"]), encoding="utf-8")
            self.assertTrue(
                should_skip_compat_duplicate(
                    "claude-code",
                    {"GROK_HOOK_EVENT": "PreToolUse"},
                    hooks_root,
                )
            )
            self.assertFalse(
                should_skip_compat_duplicate(
                    "grok-tui",
                    {"GROK_HOOK_EVENT": "PreToolUse"},
                    hooks_root,
                )
            )

    def test_multiplex_isolates_crashing_hook_preserves_sibling_deny(self) -> None:
        # Review Focus #5: crashing sibling hook logged and isolated; sibling deny still blocks
        def hook_a(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            raise RuntimeError("boom")

        def hook_b(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            return HookVerdict(
                hook_id="hook_b",
                action="deny",
                mode="enforce",
                reason="blocked",
            )

        self._register_temp_module("_ait_test_hook_crash_a", hook_a)
        self._register_temp_module("_ait_test_hook_deny_b", hook_b)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ctx = _make_ctx(root)
            event = CanonicalEvent(harness="claude-code", event="pre_tool_use", capability="shell")
            entries = [
                {"id": "hook_a", "module": "_ait_test_hook_crash_a", "fail_mode": "open"},
                {"id": "hook_b", "module": "_ait_test_hook_deny_b", "fail_mode": "open"},
            ]

            verdict = run_hooks(entries, event, ctx)
            self.assertEqual(verdict.action, "deny")
            self.assertEqual(verdict.mode, "enforce")
            self.assertEqual(verdict.reason, "blocked")

            dispatch_log = ctx.logs_root / "hook-dispatch.log"
            self.assertTrue(dispatch_log.is_file())
            log_text = dispatch_log.read_text(encoding="utf-8")
            self.assertIn("hook_a", log_text)
            self.assertIn("boom", log_text)

            # Central observe-mode enforcement: manifest mode "observe" downgrades enforce deny -> allow
            def hook_ignore_mode(
                ev: CanonicalEvent,
                c: RuntimeContext,
                cfg: dict[str, Any],
            ) -> HookVerdict:
                self.assertEqual(cfg.get("mode"), "observe")
                return HookVerdict(
                    hook_id="hook_obs",
                    action="deny",
                    mode="enforce",
                    reason="would block",
                    context="observe reminder",
                )

            self._register_temp_module("_ait_test_hook_obs", hook_ignore_mode)
            obs_event = CanonicalEvent(harness="antigravity", event="pre_tool_use", capability="shell")
            obs_verdict = run_hooks(
                [
                    {
                        "id": "hook_obs",
                        "module": "_ait_test_hook_obs",
                        "mode": {"claude-code": "enforce", "antigravity": "observe"},
                    }
                ],
                obs_event,
                ctx,
            )
            self.assertEqual(obs_verdict.action, "allow")
            self.assertEqual(obs_verdict.context, "observe reminder")

    def test_fail_closed_hook_converts_crash_to_deny(self) -> None:
        def crashing_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            raise RuntimeError("critical failure")

        self._register_temp_module("_ait_test_hook_fail_closed", crashing_hook)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ctx = _make_ctx(root)
            event = CanonicalEvent(harness="claude-code", event="pre_tool_use", capability="shell")
            verdict = run_hooks(
                [{"id": "strict_hook", "module": "_ait_test_hook_fail_closed", "fail_mode": "closed"}],
                event,
                ctx,
            )
            self.assertEqual(verdict.action, "deny")
            self.assertEqual(verdict.mode, "enforce")
            self.assertIn("strict_hook", verdict.reason)

            dispatch_log = ctx.logs_root / "hook-dispatch.log"
            self.assertTrue(dispatch_log.is_file())
            self.assertIn("critical failure", dispatch_log.read_text(encoding="utf-8"))

    def test_select_hooks_filters_by_harness_event_group_capability_and_hook_id(self) -> None:
        manifest = {
            "schemaVersion": "2.0",
            "hooks": [
                {
                    "id": "shell_guard",
                    "module": "ait_hooks.hooks.standing_order_guard",
                    "event": "pre_tool_use",
                    "group": "shell",
                    "capabilities": ["shell"],
                    "harnesses": ["claude-code", "antigravity"],
                },
                {
                    "id": "read_guard",
                    "module": "ait_hooks.hooks.glossary_skill_guard",
                    "event": "pre_tool_use",
                    "group": "files",
                    "capabilities": ["file_read", "file_search"],
                    "harnesses": ["claude-code", "antigravity"],
                },
                {
                    "id": "disabled_guard",
                    "module": "ait_hooks.hooks.disabled",
                    "event": "pre_tool_use",
                    "group": "shell",
                    "capabilities": ["shell"],
                    "harnesses": ["claude-code"],
                    "enabled": False,
                },
                {
                    "id": "multi_event_hook",
                    "module": "ait_hooks.hooks.compaction_handoff",
                    "event": ["stop", "pre_compact"],
                    "group": "lifecycle",
                    "harnesses": ["claude-code"],
                },
                {
                    "id": "universal_stop",
                    "module": "ait_hooks.hooks.command_channel_stop",
                    "event": "stop",
                    "group": "stop",
                },
            ],
        }

        ev_shell = CanonicalEvent(harness="claude-code", event="pre_tool_use", capability="shell")
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_shell)],
            ["shell_guard"],
        )
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_shell, group="shell")],
            ["shell_guard"],
        )
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_shell, group="files")],
            [],
        )
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_shell, hook_id="shell_guard")],
            ["shell_guard"],
        )
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_shell, hook_id="disabled_guard")],
            [],
        )

        # Different harness excluded
        ev_cursor = CanonicalEvent(harness="cursor", event="pre_tool_use", capability="shell")
        self.assertEqual(select_hooks(manifest, ev_cursor), [])

        # Capability match on file_search
        ev_search = CanonicalEvent(harness="antigravity", event="pre_tool_use", capability="file_search")
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_search)],
            ["read_guard"],
        )

        # Multi-event list + omitted harnesses/capabilities wildcard
        ev_stop = CanonicalEvent(harness="claude-code", event="stop")
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_stop)],
            ["multi_event_hook", "universal_stop"],
        )
        ev_stop_ag = CanonicalEvent(harness="antigravity", event="stop")
        self.assertEqual(
            [h["id"] for h in select_hooks(manifest, ev_stop_ag)],
            ["universal_stop"],
        )

        # Adapter registry lifecycle
        stub = _StubAdapter("test-registry-adapter")
        register_adapter(stub)
        try:
            self.assertIs(get_adapter("test-registry-adapter"), stub)
            self.assertIn("test-registry-adapter", list_adapters())
        finally:
            unregister_adapter("test-registry-adapter")
        with self.assertRaises(KeyError):
            get_adapter("test-registry-adapter")

    def test_subprocess_runner_executes_hook_inside_hooks_root_and_rejects_traversal(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ctx = _make_ctx(root)
            ctx.hooks_root.mkdir(parents=True)
            legacy_dir = ctx.hooks_root / "legacy"
            legacy_dir.mkdir(parents=True)

            # 1) Exit 2 + stderr -> deny
            deny_script = legacy_dir / "deny_sub.py"
            deny_script.write_text(
                "import sys\n"
                "sys.stderr.write('blocked by subprocess\\n')\n"
                "sys.exit(2)\n",
                encoding="utf-8",
                newline="\n",
            )
            # 2) Exit 0 + additionalContext JSON -> allow + context
            ctx_script = legacy_dir / "ctx_sub.py"
            ctx_script.write_text(
                "import json, sys\n"
                "data = json.loads(sys.stdin.read() or '{}')\n"
                "out = {'hookSpecificOutput': {'additionalContext': 'hello ' + data.get('k', '')}}\n"
                "sys.stdout.write(json.dumps(out))\n",
                encoding="utf-8",
                newline="\n",
            )
            # 3) Traversal script outside hooks_root MUST NEVER execute
            marker = root / "evil-executed.marker"
            evil_script = ctx.hooks_root.parent / "evil.py"
            evil_script.write_text(
                f"from pathlib import Path\n"
                f"import sys\n"
                f"Path({str(marker)!r}).write_text('pwned', encoding='utf-8')\n"
                f"sys.stderr.write('evil ran\\n')\n"
                f"sys.exit(2)\n",
                encoding="utf-8",
                newline="\n",
            )

            event = CanonicalEvent(
                harness="claude-code",
                event="pre_tool_use",
                capability="workflow",
                raw={"k": "world"},
            )

            v_deny = run_hooks(
                [{"id": "sub_deny", "runner": "subprocess", "script": "legacy/deny_sub.py"}],
                event,
                ctx,
            )
            self.assertEqual(v_deny.action, "deny")
            self.assertEqual(v_deny.mode, "enforce")
            self.assertIn("blocked by subprocess", v_deny.reason)

            # Subprocess exit 2 under manifest mode="observe" downgrades to allow and logs reason
            v_obs_sub = run_hooks(
                [
                    {
                        "id": "sub_obs",
                        "runner": "subprocess",
                        "script": "legacy/deny_sub.py",
                        "mode": {"claude-code": "observe"},
                    }
                ],
                event,
                ctx,
            )
            self.assertEqual(v_obs_sub.action, "allow")
            self.assertTrue(any("blocked by subprocess" in ln for ln in v_obs_sub.log_lines))
            obs_log = ctx.logs_root / "sub_obs.log"
            self.assertTrue(obs_log.is_file())
            self.assertIn("blocked by subprocess", obs_log.read_text(encoding="utf-8"))

            v_ctx = run_hooks(
                [{"id": "sub_ctx", "runner": "subprocess", "script": "legacy/ctx_sub.py"}],
                event,
                ctx,
            )
            self.assertEqual(v_ctx.action, "allow")
            self.assertEqual(v_ctx.context, "hello world")

            # Traversal with fail_mode="open": rejected, NOT executed, logged
            v_trav_open = run_hooks(
                [{"id": "sub_evil", "runner": "subprocess", "script": "../evil.py", "fail_mode": "open"}],
                event,
                ctx,
            )
            self.assertEqual(v_trav_open.action, "allow")
            self.assertFalse(marker.exists())
            log_text = (ctx.logs_root / "hook-dispatch.log").read_text(encoding="utf-8")
            self.assertIn("sub_evil", log_text)
            self.assertIn("escapes hooks_root", log_text)

            # Traversal with fail_mode="closed": still NOT executed, fails closed
            v_trav_closed = run_hooks(
                [{"id": "sub_evil_closed", "runner": "subprocess", "script": "../evil.py", "fail_mode": "closed"}],
                event,
                ctx,
            )
            self.assertEqual(v_trav_closed.action, "deny")
            self.assertFalse(marker.exists())

    def test_dispatch_broken_pipe_exits_zero_silently(self) -> None:
        # Review Focus #5 / Superpowers #1612: BrokenPipeError on write or flush -> exit 0, empty stderr
        stub = _StubAdapter("test-broken-pipe")
        register_adapter(stub)
        self.addCleanup(unregister_adapter, "test-broken-pipe")

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_home = root / "home"
            hooks_root = fake_home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            (hooks_root / "hooks-manifest.json").write_text(
                json.dumps({"schemaVersion": "2.0", "hooks": []}),
                encoding="utf-8",
            )

            err_write = io.StringIO()
            rc_write = dispatch.main(
                ["--harness", "test-broken-pipe", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b'{"command":"git status"}'),
                stdout=_BrokenWriteStream(),  # type: ignore[arg-type]
                stderr=err_write,
                env={"HOME": str(fake_home)},
            )
            self.assertEqual(rc_write, 0)
            self.assertEqual(err_write.getvalue(), "")

            err_flush = io.StringIO()
            rc_flush = dispatch.main(
                ["--harness", "test-broken-pipe", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b'{"command":"git status"}'),
                stdout=_BrokenFlushStream(),  # type: ignore[arg-type]
                stderr=err_flush,
                env={"HOME": str(fake_home)},
            )
            self.assertEqual(rc_flush, 0)
            self.assertEqual(err_flush.getvalue(), "")

    def test_dispatch_corrupt_stdin_and_dedup_noop_end_to_end(self) -> None:
        calls: list[str] = []

        def spy_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            calls.append(event.command)
            return HookVerdict(hook_id="spy", action="deny", mode="enforce", reason="spy triggered")

        self._register_temp_module("_ait_test_dispatch_spy", spy_hook)

        stub_claude = _StubAdapter("claude-code")
        had_claude = "claude-code" in list_adapters()
        prev_claude = get_adapter("claude-code") if had_claude else None
        register_adapter(stub_claude)

        def _restore_claude() -> None:
            if prev_claude is not None:
                register_adapter(prev_claude)
            else:
                unregister_adapter("claude-code")

        self.addCleanup(_restore_claude)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_home = root / "home"
            hooks_root = fake_home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            manifest = {
                "schemaVersion": "2.0",
                "hooks": [
                    {
                        "id": "spy",
                        "module": "_ait_test_dispatch_spy",
                        "event": "pre_tool_use",
                        "capabilities": ["shell"],
                        "harnesses": ["claude-code"],
                    }
                ],
            }
            (hooks_root / "hooks-manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            (hooks_root / ".deployed-harnesses.json").write_text(
                json.dumps(["claude-code", "cursor"]),
                encoding="utf-8",
            )

            # Verify load_manifest reads the written manifest
            loaded = load_manifest(hooks_root)
            self.assertEqual(loaded["schemaVersion"], "2.0")

            # 1) Corrupt stdin -> logs warning, returns formatted allow, does not crash or run spy hook
            out_corrupt = io.StringIO()
            err_corrupt = io.StringIO()
            rc_corrupt = dispatch.main(
                ["--harness", "claude-code", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b"\xff{truncated"),
                stdout=out_corrupt,
                stderr=err_corrupt,
                env={"HOME": str(fake_home)},
            )
            self.assertEqual(rc_corrupt, 0)
            self.assertEqual(json.loads(out_corrupt.getvalue()), {"action": "allow"})
            self.assertEqual(calls, [])
            dispatch_log = fake_home / ".aitools" / "logs" / "hook-dispatch.log"
            self.assertTrue(dispatch_log.is_file())
            self.assertIn("corrupt stdin", dispatch_log.read_text(encoding="utf-8"))

            # 2) Dedup triggered -> exits 0 with {} without running spy hook
            out_dedup = io.StringIO()
            err_dedup = io.StringIO()
            rc_dedup = dispatch.main(
                ["--harness", "claude-code", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b'{"command":"git status"}'),
                stdout=out_dedup,
                stderr=err_dedup,
                env={"HOME": str(fake_home), "CURSOR_VERSION": "3.30"},
            )
            self.assertEqual(rc_dedup, 0)
            self.assertEqual(json.loads(out_dedup.getvalue()), {})
            self.assertEqual(err_dedup.getvalue(), "")
            self.assertEqual(calls, [])

            # 3) Normal dispatch (no Cursor env) -> runs spy hook and returns formatted deny
            out_ok = io.StringIO()
            err_ok = io.StringIO()
            rc_ok = dispatch.main(
                ["--harness", "claude-code", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b'{"command":"rm -rf *"}'),
                stdout=out_ok,
                stderr=err_ok,
                env={"HOME": str(fake_home)},
            )
            self.assertEqual(rc_ok, 0)
            self.assertEqual(
                json.loads(out_ok.getvalue()),
                {"action": "deny", "reason": "spy triggered"},
            )
            self.assertEqual(calls, ["rm -rf *"])

    def test_ensure_utf8_stream_and_utf8_em_dash_dispatch(self) -> None:
        # 1) Direct unit checks for dispatch._ensure_utf8_stream() (including Windows CRLF -> LF)
        raw_direct = io.BytesIO()
        cp1252_stream = io.TextIOWrapper(raw_direct, encoding="cp1252", errors="strict", newline="\r\n")
        try:
            dispatch._ensure_utf8_stream(cp1252_stream)
            self.assertEqual(cp1252_stream.encoding.lower(), "utf-8")
            self.assertEqual(cp1252_stream.errors, "replace")
            cp1252_stream.write("blocked \u2014 use Read\n")
            cp1252_stream.flush()
        finally:
            cp1252_stream.detach()
        self.assertEqual(raw_direct.getvalue().decode("utf-8"), "blocked \u2014 use Read\n")
        self.assertIn(b"\xe2\x80\x94", raw_direct.getvalue())
        self.assertNotIn(b"\r\n", raw_direct.getvalue())

        # Stream without .reconfigure is a safe no-op
        dispatch._ensure_utf8_stream(io.StringIO())

        # Failing .reconfigure (OSError / ValueError / AttributeError) is absorbed
        for exc_cls in (OSError, ValueError, AttributeError):
            class _FailingReconfigStream:
                def reconfigure(self, **_kwargs: Any) -> None:
                    raise exc_cls("reconfigure unsupported")

            dispatch._ensure_utf8_stream(_FailingReconfigStream())  # type: ignore[arg-type]

        # 2) End-to-end UTF-8 JSON output (em-dash) through dispatch.main() on cp1252 sys.stdout
        class _Utf8StubAdapter(_StubAdapter):
            def format_output(
                self,
                verdict: HookVerdict,
                event: CanonicalEvent,
                ctx: RuntimeContext,
            ) -> tuple[int, str, str]:
                del event, ctx
                payload: dict[str, Any] = {"action": verdict.action}
                if verdict.reason:
                    payload["reason"] = verdict.reason
                return 0, json.dumps(payload, separators=(",", ":"), ensure_ascii=False) + "\n", ""

        def em_dash_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return HookVerdict(
                hook_id="emdash",
                action="deny",
                mode="enforce",
                reason="blocked \u2014 use Read",
            )

        self._register_temp_module("_ait_test_utf8_emdash", em_dash_hook)
        adapter_id = "test-utf8-emdash"
        register_adapter(_Utf8StubAdapter(adapter_id))
        self.addCleanup(unregister_adapter, adapter_id)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            fake_home = root / "home"
            hooks_root = fake_home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            manifest = {
                "schemaVersion": "2.0",
                "hooks": [
                    {
                        "id": "emdash",
                        "module": "_ait_test_utf8_emdash",
                        "event": "pre_tool_use",
                        "capabilities": ["shell"],
                        "harnesses": [adapter_id],
                    }
                ],
            }
            (hooks_root / "hooks-manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

            out_raw = io.BytesIO()
            err_raw = io.BytesIO()
            out_wrap = io.TextIOWrapper(out_raw, encoding="cp1252", errors="strict")
            err_wrap = io.TextIOWrapper(err_raw, encoding="cp1252", errors="strict")
            try:
                with mock.patch.object(sys, "stdout", out_wrap), mock.patch.object(sys, "stderr", err_wrap):
                    rc = dispatch.main(
                        ["--harness", adapter_id, "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                        stdin=io.BytesIO(b'{"command":"cat file.txt"}'),
                        env={"HOME": str(fake_home), "USERPROFILE": str(fake_home)},
                    )
                self.assertEqual(rc, 0)
                self.assertEqual(out_wrap.encoding.lower(), "utf-8")
                self.assertEqual(err_wrap.encoding.lower(), "utf-8")
            finally:
                out_wrap.detach()
                err_wrap.detach()

            raw_out_bytes = out_raw.getvalue()
            self.assertIn(b"\xe2\x80\x94", raw_out_bytes)
            self.assertEqual(
                json.loads(raw_out_bytes.decode("utf-8")),
                {"action": "deny", "reason": "blocked \u2014 use Read"},
            )
            self.assertEqual(err_raw.getvalue(), b"")

    def test_pretooluse_merge_and_run_hooks_order_independent_permutations_rfc0017_req_hen_016(self) -> None:
        """RFC-0017 REQ-HEN-016: concurrent PreToolUse verdict merging is order-independent."""
        import itertools

        v_deny = HookVerdict(
            hook_id="h-deny",
            action="deny",
            mode="enforce",
            reason="hard policy block",
            context="deny-ctx",
            telemetry=[{"type": "hook_block", "src": "sog"}],
            log_lines=["deny-log"],
            metadata={"check": "and"},
        )
        v_obs = HookVerdict(
            hook_id="h-obs",
            action="deny",
            mode="observe",
            reason="would block only",
            context="obs-ctx",
            telemetry=[{"type": "hook_warn", "src": "obs"}],
            log_lines=["obs-log"],
            metadata={"check": "package-runner"},
        )
        v_advise = HookVerdict(
            hook_id="h-advise",
            action="allow",
            mode="observe",
            context="advise-ctx",
            telemetry=[{"type": "hook_warn", "src": "gsg"}],
            log_lines=["adv-log"],
        )
        v_ask = HookVerdict(
            hook_id="h-ask",
            action="ask",
            mode="enforce",
            reason="confirm action",
            context="ask-ctx",
            telemetry=[{"type": "hook_warn", "src": "ask"}],
            log_lines=["ask-log"],
            metadata={"owner": "ask"},
        )

        # Every permutation of [deny(enforce), deny(observe), allow(advise), ask] must produce the same winner
        for perm in itertools.permutations([v_deny, v_obs, v_advise, v_ask]):
            merged = merge_verdicts(list(perm))
            self.assertEqual(merged.action, "deny")
            self.assertEqual(merged.mode, "enforce")
            self.assertEqual(merged.hook_id, "h-deny")
            self.assertEqual(merged.reason, "hard policy block")
            self.assertEqual(merged.metadata, {"check": "and"})
            self.assertEqual(set(merged.context.split("\n\n")), {"deny-ctx", "obs-ctx", "advise-ctx", "ask-ctx"})
            self.assertEqual(set(merged.log_lines), {"deny-log", "obs-log", "adv-log", "ask-log"})
            self.assertEqual(len(merged.telemetry), 4)

        # Every permutation of [ask, deny(observe), allow(advise)] must produce ask winner
        for perm in itertools.permutations([v_ask, v_obs, v_advise]):
            merged = merge_verdicts(list(perm))
            self.assertEqual(merged.action, "ask")
            self.assertEqual(merged.hook_id, "h-ask")
            self.assertEqual(merged.reason, "confirm action")
            self.assertEqual(merged.metadata, {"owner": "ask"})

        # Verify through run_hooks() in both orders: [enforce_deny, observe_advise] vs [observe_advise, enforce_deny]
        def hook_deny(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return v_deny

        def hook_adv(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return v_advise

        self._register_temp_module("_ait_test_perm_deny", hook_deny)
        self._register_temp_module("_ait_test_perm_adv", hook_adv)

        e_deny = {"id": "h-deny", "module": "_ait_test_perm_deny", "mode": "enforce"}
        e_adv = {"id": "h-advise", "module": "_ait_test_perm_adv", "mode": "observe"}

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ctx = _make_ctx(root)
            ev = CanonicalEvent(harness="claude-code", event="pre_tool_use", capability="shell")
            m1 = run_hooks([e_deny, e_adv], ev, ctx)
            m2 = run_hooks([e_adv, e_deny], ev, ctx)
            self.assertEqual(m1.action, "deny")
            self.assertEqual(m2.action, "deny")
            self.assertEqual(m1.hook_id, m2.hook_id)
            self.assertEqual(m1.reason, m2.reason)
            self.assertEqual(m1.metadata, m2.metadata)
            self.assertEqual(set(m1.context.split("\n\n")), set(m2.context.split("\n\n")))


class PathWalkTests(unittest.TestCase):
    """Unit tests for ait_hooks.lib.path_walk.resolve_safe_path (viewsesh#450/#455)."""

    def test_rejects_empty_and_nul_bytes(self) -> None:
        self.assertIsNone(resolve_safe_path(""))
        self.assertIsNone(resolve_safe_path("/tmp/a\x00b"))
        self.assertIsNone(resolve_safe_path("a.sh", "/tmp/bad\x00cwd"))

    def test_relative_anchored_to_raw_cwd_never_process_cwd(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            real_cwd = root / "real_cwd"
            other_cwd = root / "other_cwd"
            real_cwd.mkdir()
            other_cwd.mkdir()
            real_file = real_cwd / "target.sh"
            decoy_file = other_cwd / "target.sh"
            real_file.write_text("real\n", encoding="utf-8")
            decoy_file.write_text("decoy\n", encoding="utf-8")

            orig = os.getcwd()
            try:
                os.chdir(other_cwd)
                # Relative path with explicit raw_cwd MUST anchor to raw_cwd, not os.getcwd()
                got = resolve_safe_path("target.sh", str(real_cwd), must_exist=True)
                self.assertEqual(got, real_file)

                # Relative path with empty raw_cwd MUST NOT consult os.getcwd()
                self.assertIsNone(resolve_safe_path("target.sh", "", must_exist=True))
                lex = resolve_safe_path("a/../target.sh", "", must_exist=False)
                self.assertEqual(lex, Path("target.sh"))
                self.assertFalse(lex.is_absolute())

                # Leading '..' preserved on lexical relative path with empty raw_cwd
                self.assertEqual(
                    resolve_safe_path("../registries/glossary.json", "", must_exist=False),
                    Path("../registries/glossary.json"),
                )
            finally:
                os.chdir(orig)

    def test_component_wise_symlink_resolved_before_dotdot(self) -> None:
        """viewsesh#450/#455: linkSrc/../foo.sh where linkSrc -> sub/deep resolves to sub/foo.sh."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            deep = root / "sub" / "deep"
            deep.mkdir(parents=True)
            real_target = root / "sub" / "foo.sh"
            decoy_target = root / "foo.sh"
            real_target.write_text("real\n", encoding="utf-8")
            decoy_target.write_text("decoy\n", encoding="utf-8")

            link_src = root / "linkSrc"
            if not _try_symlink(link_src, Path("sub") / "deep", target_is_directory=True):
                self.skipTest("symlinks require privilege on this Windows host")

            # Relative to cwd (even when process CWD is outside root)
            outside = root / "outside"
            outside.mkdir()
            orig = os.getcwd()
            try:
                os.chdir(outside)
                got_rel = resolve_safe_path("linkSrc/../foo.sh", str(root), must_exist=True)
                self.assertEqual(got_rel, real_target)

                # Absolute path with intermediate symlink before ..
                got_abs = resolve_safe_path(str(link_src / ".." / "foo.sh"), str(outside), must_exist=True)
                self.assertEqual(got_abs, real_target)

                # Symlink inside raw_cwd itself resolved before applying relative ..
                got_cwd = resolve_safe_path("../foo.sh", str(link_src), must_exist=True)
                self.assertEqual(got_cwd, real_target)

                # Backslash-separated relative traversal on POSIX & Windows
                got_bs = resolve_safe_path("linkSrc\\..\\foo.sh", str(root), must_exist=True)
                self.assertEqual(got_bs, real_target)
            finally:
                os.chdir(orig)

    def test_dangling_symlink_with_intermediate_symlink_prefix(self) -> None:
        """Dangling dang -> linkSub/../registries/glossary.json resolves when must_exist=False, None when True."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            (root / "a" / "b").mkdir(parents=True)
            link_sub = root / "linkSub"
            if not _try_symlink(link_sub, Path("a") / "b", target_is_directory=True):
                self.skipTest("symlinks require privilege on this Windows host")

            dang = root / "dang"
            if not _try_symlink(dang, Path("linkSub") / ".." / "registries" / "glossary.json"):
                self.skipTest("symlinks require privilege on this Windows host")

            expected = root / "a" / "registries" / "glossary.json"
            self.assertEqual(resolve_safe_path("dang", str(root), must_exist=False), expected)
            self.assertIsNone(resolve_safe_path("dang", str(root), must_exist=True))

    def test_symlink_loops_and_hop_limit_fail_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            # 1. Self-loop
            self_loop = root / "self_loop"
            if not _try_symlink(self_loop, Path("self_loop")):
                self.skipTest("symlinks require privilege on this Windows host")
            self.assertIsNone(resolve_safe_path(str(self_loop), must_exist=False))
            self.assertIsNone(resolve_safe_path(str(self_loop), must_exist=True))

            # 2. Mutual loop A <-> B
            loop_a = root / "loop_a"
            loop_b = root / "loop_b"
            _try_symlink(loop_a, Path("loop_b"))
            _try_symlink(loop_b, Path("loop_a"))
            self.assertIsNone(resolve_safe_path(str(loop_a), must_exist=False))

            # 3. Parent-traversal loop: cyc -> sub/back, sub/back -> ../cyc/tail
            sub = root / "sub"
            sub.mkdir()
            cyc = root / "cyc"
            back = sub / "back"
            _try_symlink(cyc, Path("sub") / "back", target_is_directory=True)
            _try_symlink(back, Path("..") / "cyc" / "tail", target_is_directory=True)
            self.assertIsNone(resolve_safe_path("cyc", str(root), must_exist=False))

            # 4. Non-cyclic re-entry of same symlink is allowed: x/../x/real.txt
            real_dir = root / "real_dir"
            real_dir.mkdir()
            real_file = real_dir / "real.txt"
            real_file.write_text("ok\n", encoding="utf-8")
            x_link = root / "x"
            _try_symlink(x_link, Path("real_dir"), target_is_directory=True)
            self.assertEqual(resolve_safe_path("x/../x/real.txt", str(root), must_exist=True), real_file)

            # 5. Chain of exactly 40 hops succeeds; 41 hops fails closed
            chain_dir = root / "chain"
            chain_dir.mkdir()
            end_file = chain_dir / "end.txt"
            end_file.write_text("end\n", encoding="utf-8")
            prev = "end.txt"
            for idx in range(41):
                link_name = f"h{idx}"
                _try_symlink(chain_dir / link_name, Path(prev))
                prev = link_name
            # h39 -> h38 -> ... -> h0 -> end.txt = 40 symlink expansions
            self.assertEqual(resolve_safe_path("h39", str(chain_dir), must_exist=True), end_file)
            # h40 -> h39 -> ... -> h0 -> end.txt = 41 symlink expansions (> default 40)
            self.assertIsNone(resolve_safe_path("h40", str(chain_dir), must_exist=True))
            self.assertIsNone(resolve_safe_path("h40", str(chain_dir), must_exist=False))
            # Custom max_hops=3: h2 (3 hops) succeeds, h3 (4 hops) fails closed
            self.assertEqual(resolve_safe_path("h2", str(chain_dir), max_hops=3, must_exist=True), end_file)
            self.assertIsNone(resolve_safe_path("h3", str(chain_dir), max_hops=3, must_exist=True))

    def test_synthetic_windows_and_posix_backslash_handling(self) -> None:
        # Synthetic Windows drive paths (must_exist=False) work cross-platform and ignore POSIX cwd
        win_got = resolve_safe_path(
            "C:\\repos\\aitools\\registries\\glossary.json",
            "/some/posix/cwd",
            must_exist=False,
        )
        self.assertIsNotNone(win_got)
        assert win_got is not None
        self.assertEqual(win_got.as_posix().lower(), "c:/repos/aitools/registries/glossary.json")

        win_dotdot = resolve_safe_path(
            "C:\\repos\\sub\\..\\registries\\glossary.json",
            "/some/posix/cwd",
            must_exist=False,
        )
        self.assertIsNotNone(win_dotdot)
        assert win_dotdot is not None
        self.assertEqual(win_dotdot.as_posix().lower(), "c:/repos/registries/glossary.json")

        # Forward-slash Windows drive path on POSIX
        win_fwd = resolve_safe_path(
            "C:/repos/aitools/registries/glossary.json",
            "/some/posix/cwd",
            must_exist=False,
        )
        self.assertIsNotNone(win_fwd)
        assert win_fwd is not None
        self.assertEqual(win_fwd.as_posix().lower(), "c:/repos/aitools/registries/glossary.json")

        # Windows drive path with must_exist=True returns None on POSIX (and when missing on Windows)
        self.assertIsNone(
            resolve_safe_path("C:\\definitely-nonexistent-dir\\script.sh", "/tmp", must_exist=True)
        )

        # Synthetic POSIX path with must_exist=False
        syn = resolve_safe_path("/x/sub/../registries/glossary.json", must_exist=False)
        self.assertIsNotNone(syn)
        assert syn is not None
        self.assertTrue(syn.as_posix().endswith("/x/registries/glossary.json"))

        # Literal backslash in real POSIX filename preserved when file exists
        if os.name != "nt":
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp).resolve()
                literal_bs = root / 'q"uo\\te.sh'
                literal_bs.write_text("echo ok\n", encoding="utf-8")
                self.assertEqual(resolve_safe_path(str(literal_bs), must_exist=True), literal_bs)

                # Non-directory intermediate component before '..' fails when must_exist=True
                plain = root / "plain.txt"
                plain.write_text("x\n", encoding="utf-8")
                target = root / "sibling.sh"
                target.write_text("echo s\n", encoding="utf-8")
                self.assertIsNone(resolve_safe_path(str(plain / ".." / "sibling.sh"), must_exist=True))

    def test_must_exist_rejects_nonexistent_parent_dotdot_win_clamp_and_shared_hop_budget(self) -> None:
        """Code Minor #3: reject nonexistent_dir/../real.sh when must_exist=True, clamp Windows
        relative '..' at drive root on POSIX, and share hop budget cleanly across cwd + raw_path."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            real_sh = root / "real.sh"
            real_sh.write_text("#!/bin/sh\n", encoding="utf-8")

            # 1. Traversing '..' through a non-existent directory MUST fail when must_exist=True
            self.assertIsNone(
                resolve_safe_path(f"{root}/nonexistent_dir/../real.sh", str(root), must_exist=True)
            )
            self.assertIsNone(
                resolve_safe_path("nonexistent_dir/../real.sh", str(root), must_exist=True)
            )
            self.assertIsNone(
                resolve_safe_path("../real.sh", str(root / "nonexistent_cwd"), must_exist=True)
            )
            # When must_exist=False, lexical traversal of synthetic non-existent segments still works
            self.assertEqual(
                resolve_safe_path("nonexistent_dir/../real.sh", str(root), must_exist=False),
                real_sh,
            )

            # 2. Synthetic Windows relative '..' against C:\repo clamps at C:/ (never pops C:)
            win_clamped = resolve_safe_path(
                r"..\..\..\registries\glossary.json",
                r"C:\repo",
                must_exist=False,
            )
            self.assertIsNotNone(win_clamped)
            assert win_clamped is not None
            self.assertEqual(win_clamped.as_posix().lower(), "c:/registries/glossary.json")

            win_clamped_fwd = resolve_safe_path(
                "../../../registries/glossary.json",
                "C:/repo",
                must_exist=False,
            )
            self.assertIsNotNone(win_clamped_fwd)
            assert win_clamped_fwd is not None
            self.assertEqual(win_clamped_fwd.as_posix().lower(), "c:/registries/glossary.json")

            win_drive_root_rel = resolve_safe_path(
                r"\registries\glossary.json",
                r"C:\repo\sub",
                must_exist=False,
            )
            self.assertIsNotNone(win_drive_root_rel)
            assert win_drive_root_rel is not None
            self.assertEqual(win_drive_root_rel.as_posix().lower(), "c:/registries/glossary.json")

            # 3. Shared single-call hop budget across raw_cwd + raw_path
            base_dir = root / "budget_base"
            base_dir.mkdir()
            target_file = base_dir / "end.txt"
            target_file.write_text("ok\n", encoding="utf-8")

            cwd_chain = root / "cwd_chain"
            cwd_chain.mkdir()
            prev_cwd: Path = base_dir
            for idx in range(25):
                link_d = cwd_chain / f"d{idx}"
                if not _try_symlink(link_d, prev_cwd, target_is_directory=True):
                    self.skipTest("symlinks require privilege on this Windows host")
                prev_cwd = link_d

            prev_file = "end.txt"
            for idx in range(20):
                link_f = base_dir / f"f{idx}"
                _try_symlink(link_f, Path(prev_file))
                prev_file = f"f{idx}"

            # 25 hops in cwd + 20 hops in raw_path = 45 > 40 -> MUST fail closed!
            self.assertIsNone(resolve_safe_path("f19", str(cwd_chain / "d24"), must_exist=True))
            # 20 hops in cwd (d19) + 20 hops in raw_path (f19) = 40 <= 40 -> MUST succeed!
            self.assertEqual(
                resolve_safe_path("f19", str(cwd_chain / "d19"), must_exist=True),
                target_file,
            )
            # 21 hops in cwd (d20) + 20 hops in raw_path (f19) = 41 > 40 -> MUST fail closed!
            self.assertIsNone(resolve_safe_path("f19", str(cwd_chain / "d20"), must_exist=True))


if __name__ == "__main__":
    unittest.main()
