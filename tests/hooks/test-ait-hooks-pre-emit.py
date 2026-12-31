#!/usr/bin/env python3
"""test-ait-hooks-pre-emit.py -- TDD unit & E2E tests for RFC-0017 pre-emission validation & compliance logging.

Purpose: Verify RFC-0017 FIG-0017-11 (5-step pre-emission validation pipeline +
fail-open fallback) and REQ-HEN-018/019 (privacy-stripped structured compliance
logging with `durationMs` latency telemetry) across `ait_hooks.lib.pre_emit`,
`ait_hooks.runtime`, and `shared/hooks/dispatch.py`:
  - Step 1: UTF-8 encoding validation & lossy-safe surrogate/byte repair;
  - Step 2: Strip NUL (U+0000), C0/C1/DEL control chars (preserving \\n and \\t),
    and all 24 RFC-0007 REQ-HRN-108 Unicode bidirectional/invisible code points
    (including JSON-escaped sequences);
  - Step 3: Strict per-harness wire-contract & RFC 8259 JSON validation across
    all 6 harnesses (Antigravity strict protojson, Claude Code, Cursor,
    Grok TUI, Codex, Gemini CLI Golden Rule of Silence);
  - Step 4: Per-harness wire byte-cap enforcement with deterministic UTF-8-safe
    truncation + `[truncated]` marker (including multi-byte 2/3/4-byte boundaries
    and structured JSON field shrinking);
  - Step 5: Fail-open safe fallback emission on schema/serialization/internal
    failure with sanitized error logging (zero secret/PII/home-path leaks);
  - Runtime & Dispatch: wall-clock `durationMs` (`time.monotonic_ns()`) in
    `hook-compliance.jsonl` and `events.jsonl`, PII/home-path/credential
    redaction in `log_hook`/`emit_telemetry`/`emit_compliance_log`, centralized
    `dispatch.py` wiring, spawned subprocess E2E, and `< 2 ms` latency budget.

Isolation: All tests run inside temporary directories with isolated HOME/USERPROFILE.
Nothing touches the real HOME, real ~/.aitools, or repository .scratch/.

Usage: python3 tests/hooks/test-ait-hooks-pre-emit.py -v   (python on Windows)
Exit: 0 all tests pass, 1 any failure.
Safe to re-run. Platform: macOS, Windows, Linux (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import io
import json
import os
import statistics
import subprocess
import sys
import tempfile
import time
import types
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

import dispatch
from ait_hooks.adapters.antigravity import AntigravityAdapter
from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.lib import pre_emit
from ait_hooks.lib.pre_emit import (
    BIDI_INVISIBLE_CODEPOINTS,
    HARNESS_BYTE_CAPS,
    TRUNCATION_MARKER,
    PreEmitResult,
    enforce_byte_cap,
    fail_open_fallback,
    sanitize_utf8,
    strip_unsafe_chars,
    truncate_utf8_bytes,
    validate_and_sanitize,
)
from ait_hooks import runtime as ait_runtime
from ait_hooks.runtime import (
    RuntimeContext,
    build_runtime_context,
    emit_compliance_log,
    emit_telemetry,
    log_hook,
    sanitize_for_log,
)

# Exact 24 RFC-0007 REQ-HRN-108 / RFC-0042 REQ-HOK-608 invisible/bidi/line-sep codepoints
EXPECTED_24_BIDI_CODEPOINTS: tuple[int, ...] = (
    0x061C,  # ARABIC LETTER MARK
    0x200B,  # ZERO WIDTH SPACE
    0x200C,  # ZERO WIDTH NON-JOINER
    0x200D,  # ZERO WIDTH JOINER
    0x200E,  # LEFT-TO-RIGHT MARK
    0x200F,  # RIGHT-TO-LEFT MARK
    0x2028,  # LINE SEPARATOR
    0x2029,  # PARAGRAPH SEPARATOR
    0x202A,  # LEFT-TO-RIGHT EMBEDDING
    0x202B,  # RIGHT-TO-LEFT EMBEDDING
    0x202C,  # POP DIRECTIONAL FORMATTING
    0x202D,  # LEFT-TO-RIGHT OVERRIDE
    0x202E,  # RIGHT-TO-LEFT OVERRIDE
    0x2060,  # WORD JOINER
    0x2061,  # FUNCTION APPLICATION
    0x2062,  # INVISIBLE TIMES
    0x2063,  # INVISIBLE SEPARATOR
    0x2064,  # INVISIBLE PLUS
    0x2065,  # RESERVED INVISIBLE FORMAT
    0x2066,  # LEFT-TO-RIGHT ISOLATE
    0x2067,  # RIGHT-TO-LEFT ISOLATE
    0x2068,  # FIRST STRONG ISOLATE
    0x2069,  # POP DIRECTIONAL ISOLATE
    0xFEFF,  # ZERO WIDTH NO-BREAK SPACE / BOM
)


def _make_ctx(
    root: Path,
    *,
    harness: str = "antigravity",
    session_dir: Path | None = None,
    dispatch_start_ns: int | None = None,
) -> RuntimeContext:
    home = root / "home"
    aitools_dir = home / ".aitools"
    return RuntimeContext(
        harness=harness,
        home=home,
        hooks_root=aitools_dir / "hooks",
        bin_root=aitools_dir / "bin",
        logs_root=aitools_dir / "logs",
        project_root=root,
        session_dir=session_dir,
        dispatch_start_ns=dispatch_start_ns,
    )


def _isolated_env(home: Path) -> dict[str, str]:
    env = dict(os.environ)
    env["HOME"] = str(home)
    env["USERPROFILE"] = str(home)
    env.pop("AITOOLS_LOG_DIR", None)
    env.pop("CURSOR_VERSION", None)
    env.pop("CURSOR_AGENT", None)
    env.pop("GROK_SESSION_ID", None)
    return env


class TestStep1Utf8Sanitization(unittest.TestCase):
    """Step 1: UTF-8 encoding validation & lossy-safe repair."""

    def test_valid_utf8_passes_untouched(self) -> None:
        sample = "blocked \u2014 use Read \U0001f525 \u4e2d\u6587 caf\u00e9\n"
        cleaned, repaired = sanitize_utf8(sample)
        self.assertEqual(cleaned, sample)
        self.assertFalse(repaired)

    def test_lone_surrogates_repaired_lossy_safely(self) -> None:
        bad = "before\ud800mid\udfffafter"
        cleaned, repaired = sanitize_utf8(bad)
        self.assertTrue(repaired)
        self.assertEqual(cleaned, "before\ufffdmid\ufffdafter")
        # Must encode strictly to UTF-8 without raising UnicodeEncodeError
        self.assertEqual(cleaned.encode("utf-8", errors="strict").decode("utf-8"), cleaned)

    def test_invalid_raw_bytes_repaired(self) -> None:
        cleaned, repaired = sanitize_utf8(b"ok \xff\xfe end")
        self.assertTrue(repaired)
        self.assertEqual(cleaned, "ok \ufffd\ufffd end")

    def test_json_escaped_lone_surrogate_repaired_through_pipeline(self) -> None:
        raw_json = '{"decision":"deny","reason":"bad\\ud800val"}\n'
        res = validate_and_sanitize(
            harness="antigravity",
            event="pre_tool_use",
            exit_code=0,
            stdout=raw_json,
            stderr="",
        )
        self.assertEqual(res.exit_code, 0)
        self.assertEqual(res.outcome, "sanitized")
        self.assertIn("step1_utf8", res.steps_triggered)
        parsed = json.loads(res.stdout)
        self.assertEqual(parsed, {"decision": "deny", "reason": "bad\ufffdval"})
        res.stdout.encode("utf-8", errors="strict")


class TestStep2ControlAndBidiStripping(unittest.TestCase):
    """Step 2: Strip NUL, C0/C1/DEL (preserving \\n and \\t), and all 24 bidi/invisible chars."""

    def test_exact_24_bidi_codepoints_constant(self) -> None:
        self.assertEqual(len(EXPECTED_24_BIDI_CODEPOINTS), 24)
        self.assertEqual(BIDI_INVISIBLE_CODEPOINTS, frozenset(EXPECTED_24_BIDI_CODEPOINTS))
        # Single source of truth shared between runtime.py and pre_emit.py
        self.assertIs(BIDI_INVISIBLE_CODEPOINTS, ait_runtime.BIDI_INVISIBLE_CODEPOINTS)

    def test_preserves_newline_tab_and_normal_unicode(self) -> None:
        sample = "line1\tcol2\nline2 \u2014 \U0001f525 \u4e2d\u6587\n"
        cleaned, changed = strip_unsafe_chars(sample)
        self.assertEqual(cleaned, sample)
        self.assertFalse(changed)

    def test_strips_nul_all_c0_except_nl_tab_del_and_all_c1(self) -> None:
        forbidden = (
            [0x0000]
            + list(range(0x0001, 0x0009))
            + list(range(0x000B, 0x0020))
            + [0x007F]
            + list(range(0x0080, 0x00A0))
        )
        for cp in forbidden:
            raw = f"A{chr(cp)}B"
            cleaned, changed = strip_unsafe_chars(raw)
            self.assertEqual(cleaned, "AB", f"failed to strip U+{cp:04X}")
            self.assertTrue(changed, f"changed flag False for U+{cp:04X}")

    def test_strips_all_24_bidi_and_invisible_codepoints_individually(self) -> None:
        for cp in EXPECTED_24_BIDI_CODEPOINTS:
            raw = f"left{chr(cp)}right"
            cleaned, changed = strip_unsafe_chars(raw)
            self.assertEqual(cleaned, "leftright", f"failed to strip U+{cp:04X}")
            self.assertTrue(changed, f"changed flag False for U+{cp:04X}")

    def test_trojan_source_spoofing_in_json_and_escaped_controls_stripped(self) -> None:
        spoofed = (
            '{"decision":"deny","reason":"a\\u0000b\\u0007c\\rd\\u007fe\\u0085f'
            + "\u202e/* spoof */\u2066\ufeff"
            + 'g\\t\\nh"}\n'
        )
        res = validate_and_sanitize(
            harness="antigravity",
            event="pre_tool_use",
            exit_code=0,
            stdout=spoofed,
            stderr="",
        )
        self.assertEqual(res.exit_code, 0)
        self.assertEqual(res.outcome, "sanitized")
        self.assertIn("step2_strip_chars", res.steps_triggered)
        parsed = json.loads(res.stdout)
        self.assertEqual(parsed, {"decision": "deny", "reason": "abcdef/* spoof */g\t\nh"})

    def test_stderr_control_and_bidi_stripped_preserving_nl_tab(self) -> None:
        res = validate_and_sanitize(
            harness="claude-code",
            event="pre_tool_use",
            exit_code=2,
            stdout="",
            stderr="USO:\tblocked\x00\x1b[31m\u202e\nnext line\n",
        )
        self.assertEqual(res.exit_code, 2)
        self.assertEqual(res.outcome, "sanitized")
        self.assertEqual(res.stderr, "USO:\tblocked[31m\nnext line\n")


class TestStep3WireContractValidation(unittest.TestCase):
    """Step 3: Strict JSON schema & per-harness wire-contract validation."""

    def test_antigravity_valid_contracts_pass_untouched(self) -> None:
        cases = [
            ("pre_tool_use", '{"decision":"allow"}\n'),
            ("pre_tool_use", '{"decision":"deny","reason":"blocked"}\n'),
            ("pre_tool_use", '{"decision":"ask","reason":"confirm","overwrite":{"CommandLine":"ls"}}\n'),
            ("post_tool_use", "{}\n"),
            ("session_start", '{"injectSteps":[{"systemMessage":{"systemMessage":"hi"}}]}\n'),
            (
                "pre_model",
                '{"injectSteps":[{"systemMessage":{"systemMessage":"hi"}},{"errorMessage":{"userMessage":"no"}}],"terminationBehavior":"terminate"}\n',
            ),
            ("post_model", '{"terminationBehavior":"force_continue"}\n'),
            ("stop", '{"decision":"continue","reason":"keep going"}\n'),
            ("stop", "{}\n"),
        ]
        for ev, payload in cases:
            res = validate_and_sanitize("antigravity", ev, 0, payload, "")
            self.assertEqual(res.outcome, "ok", f"event={ev} payload={payload!r} err={res.error_reason!r}")
            self.assertEqual(res.exit_code, 0)
            self.assertEqual(res.stdout, payload)
            self.assertEqual(res.stderr, "")

    def test_antigravity_unknown_keys_and_bad_values_trigger_fail_open_fallback(self) -> None:
        bad_pre_tool_cases = [
            (0, '{"decision":"allow","hookSpecificOutput":{}}\n', ""),
            (0, '{"decision":"allow","unknownKey":123}\n', ""),
            (0, '{"decision":"block","reason":"nope"}\n', ""),
            (0, "{}\n", ""),
            (0, "", ""),
            (0, "[]\n", ""),
            (0, "{truncated", ""),
            (0, '{"decision":NaN}\n', ""),
            (2, '{"decision":"deny","reason":"exit2 illegal on agy"}\n', ""),
            (0, '{"decision":"allow"}\n', "unexpected stderr"),
            (0, '{"dec\\u0000ision":"deny","reason":"smuggled"}\n', ""),
        ]
        for rc, out, err in bad_pre_tool_cases:
            res = validate_and_sanitize("antigravity", "pre_tool_use", rc, out, err)
            self.assertEqual(res.outcome, "fallback", f"expected fallback for {(rc, out, err)!r}")
            self.assertEqual(res.exit_code, 0)
            self.assertEqual(res.stdout, '{"decision":"allow"}\n')
            self.assertEqual(res.stderr, "")
            self.assertIn("step5_fallback", res.steps_triggered)

        # PostToolUse unknown key -> {} fallback
        res_post = validate_and_sanitize("antigravity", "post_tool_use", 0, '{"overwriteResult":"x"}\n', "")
        self.assertEqual(res_post.outcome, "fallback")
        self.assertEqual(res_post.stdout, "{}\n")

        # PreInvocation invalid nested injectSteps -> {} fallback
        res_pre = validate_and_sanitize(
            "antigravity",
            "pre_model",
            0,
            '{"injectSteps":[{"bogus":{"x":1}}]}\n',
            "",
        )
        self.assertEqual(res_pre.outcome, "fallback")
        self.assertEqual(res_pre.stdout, "{}\n")

    def test_claude_code_valid_and_invalid_contracts(self) -> None:
        # Valid JSON, exit 2 stderr, and plain-text events
        res_json = validate_and_sanitize(
            "claude-code",
            "pre_tool_use",
            0,
            '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"note"}}\n',
            "note\n",
        )
        self.assertEqual(res_json.outcome, "ok")

        res_exit2 = validate_and_sanitize("claude-code", "pre_tool_use", 2, "", "USO: denied\n")
        self.assertEqual(res_exit2.outcome, "ok")
        self.assertEqual(res_exit2.exit_code, 2)

        res_plain = validate_and_sanitize("claude-code", "session_start", 0, "Session scratch directory: /tmp/x\n", "")
        self.assertEqual(res_plain.outcome, "ok")

        res_compact = validate_and_sanitize("claude-code", "pre_compact", 0, "Compaction note\n", "")
        self.assertEqual(res_compact.outcome, "ok")

        # Invalid foreign key on pre_tool_use -> fail-open (0, "", "")
        res_foreign = validate_and_sanitize("claude-code", "pre_tool_use", 0, '{"decision":"deny"}\n', "")
        self.assertEqual(res_foreign.outcome, "fallback")
        self.assertEqual((res_foreign.exit_code, res_foreign.stdout, res_foreign.stderr), (0, "", ""))

        # Invalid permissionDecision enum -> fallback
        res_bad_perm = validate_and_sanitize(
            "claude-code",
            "pre_tool_use",
            0,
            '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"block"}}\n',
            "",
        )
        self.assertEqual(res_bad_perm.outcome, "fallback")
        self.assertEqual((res_bad_perm.exit_code, res_bad_perm.stdout, res_bad_perm.stderr), (0, "", ""))

        # Invalid exit code (1) -> fallback
        res_bad_rc = validate_and_sanitize("claude-code", "pre_tool_use", 1, "", "err\n")
        self.assertEqual(res_bad_rc.outcome, "fallback")
        self.assertEqual((res_bad_rc.exit_code, res_bad_rc.stdout, res_bad_rc.stderr), (0, "", ""))

    def test_cursor_gemini_codex_grok_contracts(self) -> None:
        # Cursor valid & invalid
        res_cur_ok = validate_and_sanitize(
            "cursor",
            "pre_tool_use",
            0,
            '{"permission":"deny","user_message":"no","agent_message":"no"}\n',
            "",
        )
        self.assertEqual(res_cur_ok.outcome, "ok")

        res_cur_bad = validate_and_sanitize("cursor", "pre_tool_use", 0, '{"decision":"deny"}\n', "")
        self.assertEqual(res_cur_bad.outcome, "fallback")
        self.assertEqual((res_cur_bad.exit_code, res_cur_bad.stdout, res_cur_bad.stderr), (0, '{"permission":"allow"}\n', ""))

        # Gemini CLI Golden Rule of Silence: stderr or foreign key -> (0, "{}\n", "")
        res_gem_ok = validate_and_sanitize("gemini-cli", "pre_tool_use", 0, '{"decision":"deny","reason":"no"}\n', "")
        self.assertEqual(res_gem_ok.outcome, "ok")

        res_gem_stderr = validate_and_sanitize("gemini-cli", "pre_tool_use", 0, "{}\n", "noisy stderr\n")
        self.assertEqual(res_gem_stderr.outcome, "fallback")
        self.assertEqual((res_gem_stderr.exit_code, res_gem_stderr.stdout, res_gem_stderr.stderr), (0, "{}\n", ""))

        # Codex & Grok TUI valid paths and foreign-key rejections
        res_cdx_ok = validate_and_sanitize(
            "codex",
            "pre_tool_use",
            0,
            '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"blocked"}}\n',
            "",
        )
        self.assertEqual(res_cdx_ok.outcome, "ok")

        res_cdx_stop = validate_and_sanitize("codex", "stop", 0, '{"decision":"block","reason":"keep going"}\n', "")
        self.assertEqual(res_cdx_stop.outcome, "ok")

        res_cdx_bad = validate_and_sanitize("codex", "pre_tool_use", 0, '{"injectSteps":[]}\n', "")
        self.assertEqual(res_cdx_bad.outcome, "fallback")
        self.assertEqual((res_cdx_bad.exit_code, res_cdx_bad.stdout, res_cdx_bad.stderr), (0, "", ""))

        # Codex SubagentStart, PreCompact, PostCompact schema validation + 12,288 B wire cap
        self.assertEqual(HARNESS_BYTE_CAPS["codex"], 12_288)
        for ev_name, native_name in (
            ("subagent_start", "SubagentStart"),
            ("pre_compact", "PreCompact"),
            ("post_compact", "PostCompact"),
        ):
            ok_payload = (
                json.dumps(
                    {
                        "hookSpecificOutput": {
                            "hookEventName": native_name,
                            "additionalContext": f"Codex {native_name} context",
                        }
                    },
                    separators=(",", ":"),
                )
                + "\n"
            )
            res_ok = validate_and_sanitize("codex", ev_name, 0, ok_payload, "")
            self.assertEqual(res_ok.outcome, "ok", f"event={ev_name} err={res_ok.error_reason!r}")
            self.assertEqual(res_ok.stdout, ok_payload)
            self.assertEqual(res_ok.stderr, "")

            # Empty stdout allowed (silent no-op)
            res_empty = validate_and_sanitize("codex", ev_name, 0, "", "")
            self.assertEqual(res_empty.outcome, "ok")
            self.assertEqual((res_empty.exit_code, res_empty.stdout, res_empty.stderr), (0, "", ""))

            # Foreign key rejected -> fail-open (0, "", "")
            res_bad = validate_and_sanitize("codex", ev_name, 0, '{"injectSteps":[]}\n', "")
            self.assertEqual(res_bad.outcome, "fallback")
            self.assertEqual((res_bad.exit_code, res_bad.stdout, res_bad.stderr), (0, "", ""))

            # Oversized (> 12,288 B) multi-byte payload truncated deterministically <= 12,288 B
            big_payload = (
                json.dumps(
                    {
                        "hookSpecificOutput": {
                            "hookEventName": native_name,
                            "additionalContext": "\u4e2d" * 6000,
                        }
                    },
                    separators=(",", ":"),
                    ensure_ascii=False,
                )
                + "\n"
            )
            self.assertGreater(len(big_payload.encode("utf-8")), 12_288)
            res_trunc = validate_and_sanitize("codex", ev_name, 0, big_payload, "")
            self.assertEqual(res_trunc.outcome, "truncated", f"event={ev_name} err={res_trunc.error_reason!r}")
            self.assertLessEqual(len(res_trunc.stdout.encode("utf-8")), 12_288)
            parsed_trunc = json.loads(res_trunc.stdout)
            self.assertEqual(parsed_trunc["hookSpecificOutput"]["hookEventName"], native_name)
            self.assertTrue(parsed_trunc["hookSpecificOutput"]["additionalContext"].endswith(TRUNCATION_MARKER))

        res_grok_ok = validate_and_sanitize("grok-tui", "pre_tool_use", 0, '{"decision":"deny","reason":"no"}\n', "")
        self.assertEqual(res_grok_ok.outcome, "ok")

        res_grok_hso = validate_and_sanitize(
            "grok-tui",
            "post_tool_use",
            0,
            '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"fixed"}}\n',
            "",
        )
        self.assertEqual(res_grok_hso.outcome, "ok")

        res_grok_bad = validate_and_sanitize("grok-tui", "pre_tool_use", 0, '{"permission":"deny"}\n', "")
        self.assertEqual(res_grok_bad.outcome, "fallback")
        self.assertEqual((res_grok_bad.exit_code, res_grok_bad.stdout, res_grok_bad.stderr), (0, "", ""))

    def test_plain_text_session_start_and_compact_bracket_and_brace_lines_preserved(self) -> None:
        # Critical #1: Real production plain-text outputs starting with '[' or '{' must NOT fail JSON parsing
        dash_line = "[2026-12-30T03:19:25Z] [aitools-dashboard] [info] Dashboard server already running on port 8411\n"
        res_dash = validate_and_sanitize("claude-code", "session_start", 0, dash_line, "")
        self.assertEqual(res_dash.outcome, "ok")
        self.assertEqual(res_dash.stdout, dash_line)

        compact_note = "[compaction-handoff] This session was compacted.\n"
        res_post = validate_and_sanitize("claude-code", "post_compact", 0, compact_note, "")
        self.assertEqual(res_post.outcome, "ok")
        self.assertEqual(res_post.stdout, compact_note)

        res_pre_brace = validate_and_sanitize("claude-code", "pre_compact", 0, "{handoff note}\n", "")
        self.assertEqual(res_pre_brace.outcome, "ok")
        self.assertEqual(res_pre_brace.stdout, "{handoff note}\n")

        res_grok_post = validate_and_sanitize("grok-tui", "post_compact", 0, compact_note, "")
        self.assertEqual(res_grok_post.outcome, "ok")
        self.assertEqual(res_grok_post.stdout, compact_note)

        # Explicit expect_json=False protects plain-text session_start even when starting with '{'
        res_brace_plain = validate_and_sanitize(
            "claude-code", "session_start", 0, "{note} plain text\n", "", expect_json=False
        )
        self.assertEqual(res_brace_plain.outcome, "ok")
        self.assertEqual(res_brace_plain.stdout, "{note} plain text\n")

        # Explicit expect_json=True enforces JSON parsing on compact session_start
        res_bad_json = validate_and_sanitize(
            "claude-code", "session_start", 0, "[not json\n", "", expect_json=True
        )
        self.assertEqual(res_bad_json.outcome, "fallback")
        self.assertEqual(res_bad_json.stdout, "")

    def test_raw_bidi_and_control_in_json_keys_rejected_not_stripped(self) -> None:
        # Critical #2: Raw bidi/control inside JSON keys must be rejected by Step 3 -> Step 5 fallback
        smuggled_cases = [
            '{"dec\u202eision":"deny","reason":"smuggled"}\n',
            '{"dec\u200bision":"deny","reason":"smuggled"}\n',
            '{"dec\ufeffision":"deny","reason":"smuggled"}\n',
            '{"dec\x00ision":"deny","reason":"smuggled"}\n',
            # Raw unescaped C0 NUL inside JSON string violates RFC 8259
            '{"decision":"deny","reason":"a\x00b"}\n',
        ]
        for payload in smuggled_cases:
            res = validate_and_sanitize("antigravity", "pre_tool_use", 0, payload, "")
            self.assertEqual(res.outcome, "fallback", f"expected fallback for {payload!r}")
            self.assertEqual(res.exit_code, 0)
            self.assertEqual(res.stdout, '{"decision":"allow"}\n')
            self.assertIn("step5_fallback", res.steps_triggered)

    def test_step3_gemini_single_line_antigravity_oneof_and_duplicate_keys(self) -> None:
        # Important #6(1): Gemini CLI trailing blank line must be normalized to single line
        res_gem_blank = validate_and_sanitize("gemini-cli", "pre_tool_use", 0, "{}\n\n", "")
        self.assertEqual(res_gem_blank.exit_code, 0)
        self.assertEqual(res_gem_blank.stdout, "{}\n")
        self.assertEqual(res_gem_blank.outcome, "sanitized")

        # Important #6(2): Antigravity injectSteps protobuf oneof forbids both systemMessage & errorMessage
        res_oneof = validate_and_sanitize(
            "antigravity",
            "pre_model",
            0,
            '{"injectSteps":[{"systemMessage":{"systemMessage":"a"},"errorMessage":{"userMessage":"b"}}]}\n',
            "",
        )
        self.assertEqual(res_oneof.outcome, "fallback")
        self.assertEqual(res_oneof.stdout, "{}\n")

        # Important #6(3): Duplicate JSON keys must be rejected
        res_dup = validate_and_sanitize(
            "antigravity", "pre_tool_use", 0, '{"decision":"allow","decision":"deny"}\n', ""
        )
        self.assertEqual(res_dup.outcome, "fallback")
        self.assertEqual(res_dup.stdout, '{"decision":"allow"}\n')

    def test_non_rfc8259_unicode_whitespace_and_cr_around_json(self) -> None:
        # Round 2 Critical #1: Non-RFC-8259 whitespace around JSON must trigger Step 5 fallback
        bad_ws_cases = [
            '\u2028{"decision":"allow"}\u2029\n',
            '\x85{"decision":"allow"}\x85\n',
            '\x0b{"decision":"allow"}\x0c\n',
            '\x1c{"decision":"allow"}\x1f\n',
            '\xa0{"decision":"allow"}\n',
            '\u3000{"decision":"allow"}\n',
            '\ufeff{"decision":"allow"}\n',
        ]
        for payload in bad_ws_cases:
            res = validate_and_sanitize("antigravity", "pre_tool_use", 0, payload, "")
            self.assertEqual(res.outcome, "fallback", f"expected fallback for {payload!r}")
            self.assertEqual(res.exit_code, 0)
            self.assertEqual(res.stdout, '{"decision":"allow"}\n')
            self.assertIn("step5_fallback", res.steps_triggered)

        # RFC 8259 structural CR (\r) must be stripped by Step 2 on all harnesses
        for harness, payload, expected in (
            ("antigravity", '{"decision":"allow"}\r\n', '{"decision":"allow"}\n'),
            ("cursor", '{"permission":"allow"}\r\n', '{"permission":"allow"}\n'),
            ("claude-code", '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"hi"}}\r\n', '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"hi"}}\n'),
        ):
            res_cr = validate_and_sanitize(harness, "pre_tool_use", 0, payload, "")
            self.assertEqual(res_cr.outcome, "sanitized", f"expected sanitized for {harness}")
            self.assertEqual(res_cr.stdout, expected)
            self.assertNotIn("\r", res_cr.stdout)
            self.assertIn("step2_strip_chars", res_cr.steps_triggered)


class TestStep4ByteCapAndUtf8Truncation(unittest.TestCase):
    """Step 4: Per-harness byte caps & deterministic UTF-8-safe truncation with [truncated]."""

    def test_all_six_harnesses_have_explicit_byte_caps(self) -> None:
        for h in ("antigravity", "claude-code", "cursor", "opencode", "grok-tui", "codex", "gemini-cli"):
            self.assertIn(h, HARNESS_BYTE_CAPS)
            self.assertGreaterEqual(HARNESS_BYTE_CAPS[h], 8192)

    def test_plain_text_multibyte_utf8_boundaries_never_split_codepoints(self) -> None:
        # Mix 1-byte ASCII, 2-byte é, 3-byte 中 / —, and 4-byte 🔥 emoji
        text = "A\u00e9\u4e2d\u2014\U0001f525" * 10 + "\n"
        marker_len = len((TRUNCATION_MARKER + "\n").encode("utf-8"))
        # Sweep every single byte cap from marker_len through marker_len + 20
        for cap in range(marker_len, marker_len + 20):
            truncated, did_trunc = truncate_utf8_bytes(text, cap)
            self.assertTrue(did_trunc, f"expected truncation at cap={cap}")
            raw_bytes = truncated.encode("utf-8", errors="strict")
            self.assertLessEqual(len(raw_bytes), cap, f"exceeded cap={cap}: {len(raw_bytes)}")
            self.assertTrue(truncated.endswith(TRUNCATION_MARKER + "\n"))
            self.assertNotIn("\ufffd", truncated)

    def test_exact_boundary_does_not_truncate(self) -> None:
        payload = '{"decision":"deny","reason":"hello"}\n'
        exact_bytes = len(payload.encode("utf-8"))
        res_exact = validate_and_sanitize("antigravity", "pre_tool_use", 0, payload, "", max_bytes=exact_bytes)
        self.assertEqual(res_exact.outcome, "ok")
        self.assertEqual(res_exact.stdout, payload)

        # One byte over triggers deterministic JSON truncation
        longer = '{"decision":"deny","reason":"hello world extra text here"}\n'
        res_over = validate_and_sanitize(
            "antigravity",
            "pre_tool_use",
            0,
            longer,
            "",
            max_bytes=len(longer.encode("utf-8")) - 1,
        )
        self.assertEqual(res_over.outcome, "truncated")
        self.assertIn("step4_truncate", res_over.steps_triggered)
        self.assertLessEqual(len(res_over.stdout.encode("utf-8")), len(longer.encode("utf-8")) - 1)
        parsed = json.loads(res_over.stdout)
        self.assertEqual(parsed["decision"], "deny")
        self.assertTrue(parsed["reason"].endswith(TRUNCATION_MARKER))

    def test_json_truncation_multibyte_emoji_antigravity_and_cursor(self) -> None:
        # Antigravity deny with 4-byte emoji payload
        agy_payload = json.dumps({"decision": "deny", "reason": "\U0001f525" * 200}, separators=(",", ":"), ensure_ascii=False) + "\n"
        for cap in (128, 129, 130, 131, 132):
            res = validate_and_sanitize("antigravity", "pre_tool_use", 0, agy_payload, "", max_bytes=cap)
            self.assertEqual(res.outcome, "truncated")
            raw = res.stdout.encode("utf-8", errors="strict")
            self.assertLessEqual(len(raw), cap)
            parsed = json.loads(res.stdout)
            self.assertEqual(parsed["decision"], "deny")
            self.assertTrue(parsed["reason"].endswith(TRUNCATION_MARKER))
            self.assertNotIn("\ufffd", parsed["reason"])

        # Antigravity PreInvocation nested injectSteps truncation
        pre_payload = json.dumps(
            {"injectSteps": [{"systemMessage": {"systemMessage": "\u4e2d" * 300}}]},
            separators=(",", ":"),
            ensure_ascii=False,
        ) + "\n"
        res_pre = validate_and_sanitize("antigravity", "pre_model", 0, pre_payload, "", max_bytes=160)
        self.assertEqual(res_pre.outcome, "truncated")
        self.assertLessEqual(len(res_pre.stdout.encode("utf-8")), 160)
        parsed_pre = json.loads(res_pre.stdout)
        self.assertTrue(parsed_pre["injectSteps"][0]["systemMessage"]["systemMessage"].endswith(TRUNCATION_MARKER))

        # Cursor dual-field (user_message + agent_message) truncation
        cur_payload = json.dumps(
            {
                "permission": "deny",
                "user_message": "U" * 500,
                "agent_message": "A" * 500,
            },
            separators=(",", ":"),
        ) + "\n"
        res_cur = validate_and_sanitize("cursor", "pre_tool_use", 0, cur_payload, "", max_bytes=200)
        self.assertEqual(res_cur.outcome, "truncated")
        self.assertLessEqual(len(res_cur.stdout.encode("utf-8")), 200)
        parsed_cur = json.loads(res_cur.stdout)
        self.assertEqual(parsed_cur["permission"], "deny")
        self.assertTrue(
            parsed_cur["user_message"].endswith(TRUNCATION_MARKER)
            or parsed_cur["agent_message"].endswith(TRUNCATION_MARKER)
        )

    def test_unshrinkable_payload_falls_open_safely(self) -> None:
        # Huge overwrite dict cannot be safely truncated -> Step 5 fail-open fallback
        huge_overwrite = json.dumps(
            {"decision": "allow", "overwrite": {"CommandLine": "x" * 400}},
            separators=(",", ":"),
        ) + "\n"
        res = validate_and_sanitize("antigravity", "pre_tool_use", 0, huge_overwrite, "", max_bytes=100)
        self.assertEqual(res.outcome, "fallback")
        self.assertEqual(res.exit_code, 0)
        self.assertEqual(res.stdout, '{"decision":"allow"}\n')

    def test_enforce_byte_cap_direct_plain_stderr_and_invalid_cap(self) -> None:
        long_err = "E" * 200 + "\n"
        out_s, err_s, truncated, cap_err = enforce_byte_cap(
            "claude-code", "pre_tool_use", "", long_err, None, max_bytes=64
        )
        self.assertIsNone(cap_err)
        self.assertTrue(truncated)
        self.assertEqual(out_s, "")
        self.assertLessEqual(len(err_s.encode("utf-8")), 64)
        self.assertTrue(err_s.endswith(TRUNCATION_MARKER + "\n"))

        _, _, _, bad_err = enforce_byte_cap("claude-code", "pre_tool_use", "hi", "", None, max_bytes=0)
        self.assertIsNotNone(bad_err)

    def test_step4_min_wire_short_leaves_compaction_and_escaped_multileaf_fairness(self) -> None:
        # Important #5(1) & Minor #10: Pretty-printed JSON that fits compactly must NOT fall back or report truncated
        pretty = '{\n  "decision" : "allow" ,\n  "reason" : "ok"\n}\n'
        res_pretty = validate_and_sanitize("antigravity", "pre_tool_use", 0, pretty, "", max_bytes=40)
        self.assertEqual(res_pretty.outcome, "sanitized")
        self.assertEqual(res_pretty.stdout, '{"decision":"allow","reason":"ok"}\n')
        self.assertLessEqual(len(res_pretty.stdout.encode("utf-8")), 40)
        self.assertNotIn("step4_truncate", res_pretty.steps_triggered)

        # Important #5(1): Short leaf ("ok", 2 chars) must not inflate min_wire to 11-byte marker and cause false fallback
        # Compact payload: {"permission":"deny","user_message":"ok","agent_message":"[truncated]"} = 72 bytes
        # If "ok" were inflated to "[truncated]", min_wire would become 81 bytes > cap=76 -> spurious fallback.
        short_and_long = json.dumps(
            {"permission": "deny", "user_message": "ok", "agent_message": "A" * 200},
            separators=(",", ":"),
        ) + "\n"
        res_short = validate_and_sanitize("cursor", "pre_tool_use", 0, short_and_long, "", max_bytes=76)
        self.assertEqual(res_short.outcome, "truncated")
        self.assertLessEqual(len(res_short.stdout.encode("utf-8")), 76)
        parsed_short = json.loads(res_short.stdout)
        self.assertEqual(parsed_short["user_message"], "ok")
        self.assertTrue(parsed_short["agent_message"].endswith(TRUNCATION_MARKER))

        # Important #5(2): Escaped chars (") in secondary leaf must not starve primary leaf to bare [truncated]
        escaped_dual = json.dumps(
            {"permission": "deny", "user_message": "U" * 200, "agent_message": '"' * 200},
            separators=(",", ":"),
        ) + "\n"
        res_esc = validate_and_sanitize("cursor", "pre_tool_use", 0, escaped_dual, "", max_bytes=200)
        self.assertEqual(res_esc.outcome, "truncated")
        self.assertLessEqual(len(res_esc.stdout.encode("utf-8")), 200)
        parsed_esc = json.loads(res_esc.stdout)
        self.assertEqual(parsed_esc["permission"], "deny")
        self.assertTrue(parsed_esc["user_message"].endswith(TRUNCATION_MARKER))
        self.assertTrue(parsed_esc["agent_message"].endswith(TRUNCATION_MARKER))
        self.assertGreater(len(parsed_esc["user_message"]), len(TRUNCATION_MARKER) + 10)
        self.assertGreater(len(parsed_esc["agent_message"]), len(TRUNCATION_MARKER) + 5)


class TestStep5FailOpenAndSanitizedLogging(unittest.TestCase):
    """Step 5: Fail-open fallback logs sanitized error without leaking secrets or home paths."""

    def test_schema_failure_with_secrets_logs_sanitized_error_and_never_leaks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ctx = _make_ctx(root, harness="antigravity")
            fake_cred = "sk" + "-ant-api03-SuperSecretKey9876543210"
            fake_home_path = f"{ctx.home}/private/keys.env"
            bad_payload = json.dumps(
                {
                    "decision": "allow",
                    "leakedField": f"Authorization: Bearer MyTopCredValue123456 {fake_cred} {fake_home_path} bob@private.org",
                }
            ) + "\n"

            res = validate_and_sanitize("antigravity", "pre_tool_use", 0, bad_payload, "", ctx=ctx)
            self.assertEqual(res.outcome, "fallback")
            self.assertEqual((res.exit_code, res.stdout, res.stderr), (0, '{"decision":"allow"}\n', ""))

            dispatch_log = ctx.logs_root / "hook-dispatch.log"
            self.assertTrue(dispatch_log.is_file())
            log_text = dispatch_log.read_text(encoding="utf-8")
            self.assertIn("leakedField", log_text)
            self.assertNotIn("MyTopCredValue123456", log_text)
            self.assertNotIn("SuperSecretKey9876543210", log_text)
            self.assertNotIn(str(ctx.home), log_text)
            self.assertNotIn("bob@private.org", log_text)

    def test_unexpected_exception_fails_open_and_redacts_exception_text(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ctx = _make_ctx(root, harness="antigravity")
            exc_msg = f"boom at {ctx.home}/app with Bearer VerySensitiveVal999999"
            with mock.patch.object(pre_emit.json, "loads", side_effect=RuntimeError(exc_msg)):
                res = validate_and_sanitize("antigravity", "pre_tool_use", 0, '{"decision":"deny"}\n', "", ctx=ctx)

            self.assertEqual(res.outcome, "fallback")
            self.assertEqual((res.exit_code, res.stdout, res.stderr), (0, '{"decision":"allow"}\n', ""))
            self.assertIn("step5_fallback", res.steps_triggered)
            self.assertNotIn("VerySensitiveVal999999", res.error_reason)
            self.assertNotIn(str(ctx.home), res.error_reason)
            self.assertIn("[REDACTED]", res.error_reason)
            self.assertIn("~/app", res.error_reason)

            log_text = (ctx.logs_root / "hook-dispatch.log").read_text(encoding="utf-8")
            self.assertNotIn("VerySensitiveVal999999", log_text)
            self.assertNotIn(str(ctx.home), log_text)

    def test_fail_open_fallback_helper_per_harness(self) -> None:
        self.assertEqual(fail_open_fallback("antigravity", "pre_tool_use"), (0, '{"decision":"allow"}\n', ""))
        self.assertEqual(fail_open_fallback("antigravity", "pre_model"), (0, "{}\n", ""))
        self.assertEqual(fail_open_fallback("cursor", "pre_tool_use"), (0, '{"permission":"allow"}\n', ""))
        self.assertEqual(fail_open_fallback("cursor", "post_tool_use"), (0, "{}\n", ""))
        self.assertEqual(fail_open_fallback("gemini-cli", "pre_tool_use"), (0, "{}\n", ""))
        self.assertEqual(fail_open_fallback("claude-code", "pre_tool_use"), (0, "", ""))
        self.assertEqual(fail_open_fallback("codex", "pre_tool_use"), (0, "", ""))
        self.assertEqual(fail_open_fallback("grok-tui", "pre_tool_use"), (0, "", ""))


class TestRuntimePiiRedactionAndDurationLogging(unittest.TestCase):
    """RFC-0017 REQ-HEN-019: PII/home-path/secret stripping & durationMs telemetry."""

    def test_sanitize_for_log_replaces_home_paths_cross_platform(self) -> None:
        real_home = os.path.expanduser("~")
        custom_home = "/opt/custom-home/alice"
        raw = (
            f"real={real_home}/repos/aitools "
            f"custom={custom_home}/.env "
            "mac=/Users/jdoe/Documents/a.txt "
            "lin=/home/ubuntu/.ssh/id_rsa "
            "win=C:\\Users\\jdoe\\AppData\\cfg.json "
            "winfwd=C:/Users/jdoe/repos/app "
            "url=https://example.com/Users/123"
        )
        cleaned = sanitize_for_log(raw, home=custom_home)
        if real_home and real_home not in ("~", "/"):
            self.assertNotIn(real_home, cleaned)
        self.assertNotIn(custom_home, cleaned)
        self.assertNotIn("/Users/jdoe", cleaned)
        self.assertNotIn("/home/ubuntu", cleaned)
        self.assertNotIn("C:\\Users\\jdoe", cleaned)
        self.assertNotIn("C:/Users/jdoe", cleaned)
        self.assertIn("~/repos/aitools", cleaned)
        self.assertIn("~/.env", cleaned)
        self.assertIn("~/Documents/a.txt", cleaned)
        self.assertIn("~/.ssh/id_rsa", cleaned)
        self.assertIn("~\\AppData\\cfg.json", cleaned)
        self.assertIn("~/repos/app", cleaned)
        # URL segment after hostname must NOT be corrupted
        self.assertIn("https://example.com/Users/123", cleaned)

    def test_sanitize_for_log_windows_git_bash_case_insensitive_and_trailing_dot(self) -> None:
        # Important #4: MSYS2 /c/Users, case-variant C:\users, custom Windows case, sentence-ending dot
        raw = (
            "msys=/c/Users/jdoe/.env "
            "msys_low=/C/users/jdoe/app "
            "win_low=C:\\users\\jdoe\\.env "
            "custom_win=c:/users/alice/work "
            "dot=/opt/custom-home/alice. "
            "url=https://example.com/c/Users/123"
        )
        cleaned = sanitize_for_log(raw, home="/opt/custom-home/alice")
        self.assertNotIn("/c/Users/jdoe", cleaned)
        self.assertNotIn("/C/users/jdoe", cleaned)
        self.assertNotIn("C:\\users\\jdoe", cleaned)
        self.assertNotIn("/opt/custom-home/alice", cleaned)
        self.assertIn("msys=~/.env", cleaned)
        self.assertIn("msys_low=~/app", cleaned)
        self.assertIn("win_low=~\\.env", cleaned)
        self.assertIn("dot=~.", cleaned)
        self.assertIn("https://example.com/c/Users/123", cleaned)

        cleaned_win_custom = sanitize_for_log(
            "cfg=c:/users/alice/work and C:\\USERS\\ALICE\\x",
            home="C:\\Users\\Alice",
        )
        self.assertNotIn("alice", cleaned_win_custom.lower())
        self.assertIn("cfg=~/work", cleaned_win_custom)
        self.assertIn("~\\x", cleaned_win_custom)

    def test_sanitize_for_log_json_quoted_delimiters_token_url_and_no_false_positives(self) -> None:
        # Important #3: JSON-quoted secrets, commas/spaces inside quotes, Authorization: Token, URL creds, zero false positives
        json_cred = '{"api_' + 'key":"mySuperSecret123456","pass' + 'word":"mySecretPass99"}'
        comma_cred = "api_" + 'key="abc12345,secretTail999"'
        space_cred = "tok" + 'en="my secret phrase"'
        auth_tok = "Authorization: Tok" + "en MyGhStyleAuthVal123456"
        url_cred = "https://alice:p!ss:word@host.example.com/repo"
        benign = (
            "bypassed: standing-order-guard | "
            "test_pass: all_checks_ok | "
            "unexpected tok" + "en: invalid_char | "
            "tokenizer: whitespace | "
            "pass_count=10"
        )
        raw = " || ".join([json_cred, comma_cred, space_cred, auth_tok, url_cred, benign])
        cleaned = sanitize_for_log(raw)

        for leaked in (
            "mySuperSecret123456",
            "mySecretPass99",
            "abc12345",
            "secretTail999",
            "my secret phrase",
            "MyGhStyleAuthVal123456",
            "p!ss:word",
        ):
            self.assertNotIn(leaked, cleaned, f"secret leaked: {leaked}")

        self.assertIn('"api_' + 'key":"[REDACTED]"', cleaned)
        self.assertIn('"pass' + 'word":"[REDACTED]"', cleaned)
        self.assertIn("https://alice:[REDACTED]@host.example.com/repo", cleaned)
        self.assertIn("bypassed: standing-order-guard", cleaned)
        self.assertIn("test_pass: all_checks_ok", cleaned)
        self.assertIn("unexpected tok" + "en: invalid_char", cleaned)
        self.assertIn("tokenizer: whitespace", cleaned)
        self.assertIn("pass_count=10", cleaned)

    def test_sanitize_for_log_concatenated_env_url_ports_brackets_tuples_and_redos_linear(self) -> None:
        # Round 2 Important #2 (ReDoS), Important #3 (PGPASSWORD/AUTHTOKEN/CLIENTSECRET, URL port+?/#, = prose), Minor #4/#5
        pg_env = "PGPASS" + "WORD=supersecret123"
        auth_env = "AUTHTOK" + "EN=superauth456"
        client_env = "CLIENTSEC" + "RET=superclient789"
        eq_prose = "invalid tok" + "en=MySecret123456"
        bracketed = "[api_" + "key=abc123456] (auth_tok" + "en=xyz987654)"
        url_query = "https://example.com:8443?email=alice@corp.org"
        url_frag = "https://host:8080#section@2"
        caps_neg = "TOKENIZER: fast | SECRETARY: note"
        raw = " | ".join([pg_env, auth_env, client_env, eq_prose, bracketed, url_query, url_frag, caps_neg])
        cleaned = sanitize_for_log(raw, max_chars=1024)

        for leaked in ("supersecret123", "superauth456", "superclient789", "MySecret123456", "abc123456", "xyz987654", "alice@corp.org"):
            self.assertNotIn(leaked, cleaned, f"leaked: {leaked}")

        self.assertIn("[api_" + "key=[REDACTED]]", cleaned)
        self.assertIn("(auth_tok" + "en=[REDACTED])", cleaned)
        self.assertIn("https://example.com:8443?email=[REDACTED_EMAIL]", cleaned)
        self.assertIn("https://host:8080#section@2", cleaned)
        self.assertIn("TOKENIZER: fast", cleaned)
        self.assertIn("SECRETARY: note", cleaned)

        # Minor #4: tuple elements in telemetry records must also be sanitized
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            session_dir = root / "sess-tup"
            session_dir.mkdir(parents=True)
            ctx = _make_ctx(root, session_dir=session_dir)
            emit_telemetry(
                [{"type": "hook_warn", "src": "t", "d": {"items": (f"{ctx.home}/a.txt", "Bearer TupleCredVal123456")}}],
                ctx,
            )
            ev_rec = json.loads((session_dir / "events.jsonl").read_text(encoding="utf-8").splitlines()[0])
            self.assertEqual(ev_rec["d"]["items"][0], "~/a.txt")
            self.assertNotIn("TupleCredVal123456", ev_rec["d"]["items"][1])
            self.assertIn("[REDACTED]", ev_rec["d"]["items"][1])

        # Important #2: ReDoS guard — 10 KB repeated keyword input must execute in linear time (< 20 ms)
        adversarial = ("tok" + "en") * 2000 + " no_sep"
        t0 = time.perf_counter_ns()
        _ = sanitize_for_log(adversarial)
        dt_ms = (time.perf_counter_ns() - t0) / 1_000_000.0
        self.assertLess(dt_ms, 20.0, f"ReDoS regression in sanitize_for_log: {dt_ms:.2f} ms on 10 KB input")

        # Round 3 Important #1: Callback linearity guard — 40 KB repeated colon-delimited kv must run in O(N) (< 50 ms)
        repeated_kv = ("tok" + "en: abcdef123456 ") * 2000
        t1 = time.perf_counter_ns()
        scrubbed_kv = sanitize_for_log(repeated_kv)
        dt_kv_ms = (time.perf_counter_ns() - t1) / 1_000_000.0
        self.assertLess(dt_kv_ms, 50.0, f"O(N^2) callback regression in _redact_kv_match: {dt_kv_ms:.2f} ms on 40 KB")
        self.assertNotIn("abcdef123456", scrubbed_kv)

        # Round 4 Important #1: O(N) linearity guards on dotted/hyphenated/JWT payloads (no _EMAIL_PII_RE/_URL_CRED_RE/_JWT_CRED_RE ReDoS)
        for label, payload in (
            ("dotted_40kb", "a." * 20000),
            ("hyphen_40kb", "a-" * 20000),
            ("dotted_at_40kb", "a." * 20000 + "@x"),
            ("jwt_prefix_20kb", "eyJ-" * 5000),
        ):
            ts = time.perf_counter_ns()
            _ = sanitize_for_log(payload)
            elapsed_ms = (time.perf_counter_ns() - ts) / 1_000_000.0
            self.assertLess(elapsed_ms, 50.0, f"O(N^2) regex regression on {label}: {elapsed_ms:.2f} ms")

        # Round 4 Minor #1: Underscore/digit-prefixed identifiers before colon-delimited cred must still redact
        prefixed_ident = " | ".join(
            [
                "foo_invalid tok" + "en: secret123456",
                "err_bad tok" + "en: secret654321",
                "1bad tok" + "en: secret999888",
            ]
        )
        cleaned_pref = sanitize_for_log(prefixed_ident)
        for leaked in ("secret123456", "secret654321", "secret999888"):
            self.assertNotIn(leaked, cleaned_pref, f"identifier-prefixed cred leaked: {leaked}")

        # Round 3 Minor #1: SECRETKEY and digit-suffixed credential env vars redact without false positives
        rotated = " | ".join(
            [
                "SEC" + "RETKEY=supersecret123",
                "AWSSEC" + "RETKEY=superawssecret456",
                "PASS" + "WORD2=mysecretpass22",
                "TOK" + "EN2=mytokenval1234",
                "API" + "KEY1=myapikey123456",
                "Pass" + "word2=mycamelpass222",
                "max_tokens=100",
            ]
        )
        cleaned_rot = sanitize_for_log(rotated)
        for leaked in (
            "supersecret123",
            "superawssecret456",
            "mysecretpass22",
            "mytokenval1234",
            "myapikey123456",
            "mycamelpass222",
        ):
            self.assertNotIn(leaked, cleaned_rot, f"rotated cred leaked: {leaked}")
        self.assertIn("max_tokens=100", cleaned_rot)

    def test_sanitize_for_log_redacts_credentials_emails_and_caps_bodies(self) -> None:
        bearer_str = "Authorization: Bearer " + "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcDEF123456"
        anth_str = "sk" + "-ant-api03-abcdef1234567890"
        gh_str = "gh" + "p_1234567890abcdef123456"
        aws_str = "AKI" + "A1234567890ABCDEF"
        kv_str = "MY_API" + "_KEY" + "=" + "supervalue987654"
        pw_str = "db_pass" + "word" + "=" + "mysecretpass12"
        email_str = "contact alice.smith@example.org"
        benign_str = "actions/checkout@v7 max_count=10"

        raw = " | ".join([bearer_str, anth_str, gh_str, aws_str, kv_str, pw_str, email_str, benign_str])
        cleaned = sanitize_for_log(raw)

        for leaked in (
            "eyJhbGciOiJIUzI1NiJ9",
            "abcdef1234567890",
            "1234567890abcdef123456",
            "A1234567890ABCDEF",
            "supervalue987654",
            "mysecretpass12",
            "alice.smith@example.org",
        ):
            self.assertNotIn(leaked, cleaned, f"secret/PII leaked: {leaked}")

        self.assertIn("[REDACTED]", cleaned)
        self.assertIn("[REDACTED_EMAIL]", cleaned)
        self.assertIn("actions/checkout@v7", cleaned)
        self.assertIn("max_count=10", cleaned)

        # Oversized raw file/prompt dump is truncated cleanly
        huge_body = "RAW_PROMPT_BODY " * 200
        capped = sanitize_for_log(huge_body, max_chars=256)
        self.assertLessEqual(len(capped), 256)
        self.assertTrue(capped.endswith(TRUNCATION_MARKER))

    def test_log_hook_scrubs_home_paths_secrets_and_control_chars(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ctx = _make_ctx(root)
            secret_val = "gh" + "p_SecretValue1234567890"
            log_hook(
                "standing-order-guard",
                "warn",
                f"[WOULD-BLOCK] cmd at {ctx.home}/work with Bearer {secret_val}\u202e\x00",
                ctx,
            )
            line = (ctx.logs_root / "standing-order-guard.log").read_text(encoding="utf-8").strip()
            self.assertIn("[WOULD-BLOCK]", line)
            self.assertIn("~/work", line)
            self.assertIn("[REDACTED]", line)
            self.assertNotIn(str(ctx.home), line)
            self.assertNotIn("SecretValue1234567890", line)
            self.assertNotIn("\u202e", line)
            self.assertNotIn("\x00", line)

    def test_emit_telemetry_includes_duration_ms_and_sanitizes_strings(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            session_dir = root / "session-dur"
            session_dir.mkdir(parents=True)
            start_ns = time.monotonic_ns() - 7_500_000  # ~7 ms ago
            ctx = _make_ctx(root, session_dir=session_dir, dispatch_start_ns=start_ns)

            emit_telemetry(
                [
                    {
                        "type": "hook_warn",
                        "src": "sog",
                        "d": {
                            "check": "and",
                            "path": f"{ctx.home}/secret.sh",
                            "note": "Bearer SuperCredVal123456",
                        },
                    }
                ],
                ctx,
            )

            lines = (session_dir / "events.jsonl").read_text(encoding="utf-8").splitlines()
            self.assertEqual(len(lines), 1)
            rec = json.loads(lines[0])
            self.assertEqual(rec["type"], "hook_warn")
            self.assertEqual(rec["src"], "sog")
            self.assertIsInstance(rec["durationMs"], int)
            self.assertGreaterEqual(rec["durationMs"], 5)
            self.assertEqual(rec["d"]["path"], "~/secret.sh")
            self.assertNotIn("SuperCredVal123456", rec["d"]["note"])
            self.assertIn("[REDACTED]", rec["d"]["note"])
            # Preserve existing key order so legacy substring checks stay intact
            self.assertIn('"type":"hook_warn","src":"sog","d":{', lines[0])

    def test_emit_compliance_log_writes_structured_privacy_stripped_jsonl(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            ctx = _make_ctx(root, harness="antigravity")
            emit_compliance_log(
                ctx=ctx,
                event="pre_tool_use",
                native_event="PreToolUse",
                hook_id="standing-order-guard",
                decision="allow",
                mode="observe",
                validation_outcome="ok",
                exit_code=0,
                duration_ms=4,
            )
            comp_file = ctx.logs_root / "hook-compliance.jsonl"
            self.assertTrue(comp_file.is_file())
            raw = comp_file.read_bytes()
            self.assertNotIn(b"\r\n", raw)
            rec = json.loads(raw.decode("utf-8").strip())
            self.assertEqual(rec["schemaVersion"], "1.0")
            self.assertRegex(rec["timestamp"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
            self.assertEqual(rec["harness"], "antigravity")
            self.assertEqual(rec["event"], "pre_tool_use")
            self.assertEqual(rec["nativeEvent"], "PreToolUse")
            self.assertEqual(rec["hookId"], "standing-order-guard")
            self.assertEqual(rec["decision"], "allow")
            self.assertEqual(rec["mode"], "observe")
            self.assertEqual(rec["validationOutcome"], "ok")
            self.assertEqual(rec["exitCode"], 0)
            self.assertEqual(rec["durationMs"], 4)

            # Rotation when exceeding max_bytes and fail-safe when logs_root is unwritable
            for idx in range(4):
                emit_compliance_log(
                    ctx=ctx,
                    event="pre_tool_use",
                    native_event="PreToolUse",
                    hook_id=f"rot-{idx}",
                    decision="allow",
                    mode="observe",
                    validation_outcome="ok",
                    exit_code=0,
                    duration_ms=idx,
                    max_bytes=120,
                    backup_count=2,
                )
            self.assertTrue((ctx.logs_root / "hook-compliance.jsonl.1").is_file())
            self.assertTrue((ctx.logs_root / "hook-compliance.jsonl.2").is_file())
            self.assertFalse((ctx.logs_root / "hook-compliance.jsonl.3").exists())

            bad_logs = root / "not-a-dir"
            bad_logs.write_text("blocker", encoding="utf-8")
            bad_ctx = build_runtime_context(
                "antigravity",
                env={"HOME": str(root / "home"), "AITOOLS_LOG_DIR": str(bad_logs)},
                dispatch_start_ns=time.monotonic_ns(),
            )
            self.assertIsNotNone(bad_ctx.dispatch_start_ns)
            emit_compliance_log(
                ctx=bad_ctx,
                event="pre_tool_use",
                native_event="PreToolUse",
                hook_id="x",
                decision="allow",
                mode="observe",
                validation_outcome="ok",
                exit_code=0,
                duration_ms=0,
            )


class TestDispatchIntegrationAndLatency(unittest.TestCase):
    """End-to-end dispatch.py wiring, compliance/event durationMs, and < 2 ms overhead."""

    def _register_temp_module(self, mod_name: str, eval_fn: Any) -> None:
        mod = types.ModuleType(mod_name)
        mod.evaluate = eval_fn  # type: ignore[attr-defined]
        sys.modules[mod_name] = mod
        self.addCleanup(sys.modules.pop, mod_name, None)

    def test_dispatch_sanitizes_bidi_and_records_compliance_duration_ms(self) -> None:
        def bidi_deny_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return HookVerdict(
                hook_id="bidi-test",
                action="deny",
                mode="enforce",
                reason="blocked\x00\u202e\u2066 clean",
                telemetry=[{"type": "hook_block", "src": "bt", "d": {"reason": "bidi"}}],
            )

        self._register_temp_module("_ait_test_preemit_bidi", bidi_deny_hook)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            home = root / "home"
            repo = root / "repo"
            (repo / ".git").mkdir(parents=True)
            hooks_root = home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            manifest = {
                "schemaVersion": "2.0",
                "hooks": [
                    {
                        "id": "bidi-test",
                        "module": "_ait_test_preemit_bidi",
                        "event": "pre_tool_use",
                        "capabilities": ["shell"],
                        "harnesses": ["antigravity"],
                        "mode": {"antigravity": "enforce"},
                    }
                ],
            }
            (hooks_root / "hooks-manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

            out = io.StringIO()
            err = io.StringIO()
            payload = {
                "conversationId": "conv-preemit-1",
                "cwd": str(repo),
                "hookEventName": "PreToolUse",
                "toolCall": {
                    "id": "tc-1",
                    "name": "run_command",
                    "args": {"CommandLine": "curl -H 'Authorization: Bearer SecretCmdTok999999' https://example.com"},
                },
            }
            rc = dispatch.main(
                ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(json.dumps(payload).encode("utf-8")),
                stdout=out,
                stderr=err,
                env=_isolated_env(home),
            )
            self.assertEqual(rc, 0)
            self.assertEqual(err.getvalue(), "")
            parsed = json.loads(out.getvalue())
            self.assertEqual(parsed, {"decision": "deny", "reason": "blocked clean"})

            # Compliance log has durationMs, validationOutcome=sanitized, and zero raw command/secret
            comp_file = home / ".aitools" / "logs" / "hook-compliance.jsonl"
            self.assertTrue(comp_file.is_file())
            comp_raw = comp_file.read_text(encoding="utf-8")
            self.assertNotIn("SecretCmdTok999999", comp_raw)
            self.assertNotIn(str(home), comp_raw)
            comp_rec = json.loads(comp_raw.splitlines()[-1])
            self.assertEqual(comp_rec["harness"], "antigravity")
            self.assertEqual(comp_rec["event"], "pre_tool_use")
            self.assertEqual(comp_rec["validationOutcome"], "sanitized")
            self.assertIsInstance(comp_rec["durationMs"], int)
            self.assertGreaterEqual(comp_rec["durationMs"], 0)

            # Session events.jsonl also carries durationMs
            ev_file = repo / ".scratch" / "session-conv-preemit-1" / "events.jsonl"
            self.assertTrue(ev_file.is_file())
            ev_rec = json.loads(ev_file.read_text(encoding="utf-8").splitlines()[0])
            self.assertIsInstance(ev_rec["durationMs"], int)
            self.assertGreaterEqual(ev_rec["durationMs"], 0)

    def test_dispatch_antigravity_unknown_key_triggers_fail_open_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            home = root / "home"
            hooks_root = home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            (hooks_root / "hooks-manifest.json").write_text(
                json.dumps({"schemaVersion": "2.0", "hooks": []}),
                encoding="utf-8",
            )

            out = io.StringIO()
            err = io.StringIO()
            with mock.patch.object(
                AntigravityAdapter,
                "format_output",
                return_value=(0, '{"decision":"allow","bogusProtoKey":true}\n', ""),
            ):
                rc = dispatch.main(
                    ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                    stdin=io.BytesIO(
                        json.dumps(
                            {
                                "conversationId": "conv-fallback-1",
                                "toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}},
                            }
                        ).encode("utf-8")
                    ),
                    stdout=out,
                    stderr=err,
                    env=_isolated_env(home),
                )

            self.assertEqual(rc, 0)
            self.assertEqual(out.getvalue(), '{"decision":"allow"}\n')
            self.assertEqual(err.getvalue(), "")

            comp_rec = json.loads(
                (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()[-1]
            )
            self.assertEqual(comp_rec["validationOutcome"], "fallback")
            self.assertEqual(comp_rec["exitCode"], 0)
            self.assertIsInstance(comp_rec["durationMs"], int)

            dispatch_log = (home / ".aitools" / "logs" / "hook-dispatch.log").read_text(encoding="utf-8")
            self.assertIn("bogusProtoKey", dispatch_log)

    def test_dispatch_format_output_exception_and_unknown_harness_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            home = root / "home"
            hooks_root = home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            (hooks_root / "hooks-manifest.json").write_text(
                json.dumps({"schemaVersion": "2.0", "hooks": []}),
                encoding="utf-8",
            )

            # 1) format_output raises RuntimeError with secret + home path -> fail-open Antigravity allow + redacted logs
            out1 = io.StringIO()
            err1 = io.StringIO()
            with mock.patch.object(
                AntigravityAdapter,
                "format_output",
                side_effect=RuntimeError(f"crash at {home}/secret with Bearer TopSecretVal123456"),
            ):
                rc1 = dispatch.main(
                    ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                    stdin=io.BytesIO(
                        json.dumps(
                            {"toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}}}
                        ).encode("utf-8")
                    ),
                    stdout=out1,
                    stderr=err1,
                    env=_isolated_env(home),
                )
            self.assertEqual(rc1, 0)
            self.assertEqual(out1.getvalue(), '{"decision":"allow"}\n')
            self.assertEqual(err1.getvalue(), "")

            comp_lines = (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()
            rec1 = json.loads(comp_lines[-1])
            self.assertEqual(rec1["validationOutcome"], "fallback")
            self.assertNotIn("TopSecretVal123456", json.dumps(rec1))
            self.assertNotIn(str(home), json.dumps(rec1))

            # 2) Unknown harness -> fail-open {} + compliance record
            out2 = io.StringIO()
            err2 = io.StringIO()
            rc2 = dispatch.main(
                ["--harness", "nonexistent-harness", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b"{}"),
                stdout=out2,
                stderr=err2,
                env=_isolated_env(home),
            )
            self.assertEqual(rc2, 0)
            self.assertEqual(out2.getvalue(), "{}\n")
            self.assertEqual(err2.getvalue(), "")
            comp_lines2 = (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()
            rec2 = json.loads(comp_lines2[-1])
            self.assertEqual(rec2["harness"], "nonexistent-harness")
            self.assertEqual(rec2["validationOutcome"], "fallback")
            self.assertIsInstance(rec2["durationMs"], int)

    def test_spawned_cli_subprocess_e2e_antigravity_and_claude_code(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            home = root / "home"
            repo = root / "repo"
            (repo / ".git").mkdir(parents=True)

            # 1) Antigravity clean PreToolUse via real dispatch.py subprocess
            proc = subprocess.run(
                [
                    sys.executable,
                    str(HOOKS_DIR / "dispatch.py"),
                    "--harness",
                    "antigravity",
                    "--event",
                    "PreToolUse",
                    "--group",
                    "shell",
                ],
                input=json.dumps(
                    {
                        "conversationId": "subproc-agy-1",
                        "cwd": str(repo),
                        "hookEventName": "PreToolUse",
                        "toolCall": {"id": "t1", "name": "run_command", "args": {"CommandLine": "git status"}},
                    }
                ).encode("utf-8"),
                capture_output=True,
                env=_isolated_env(home),
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr.decode("utf-8", errors="replace"))
            self.assertEqual(proc.stdout.decode("utf-8"), '{"decision":"allow"}\n')
            self.assertEqual(proc.stderr, b"")

            # 2) Claude Code enforce-mode violation via real dispatch.py subprocess (exit 2 + stderr)
            proc_cc = subprocess.run(
                [
                    sys.executable,
                    str(HOOKS_DIR / "dispatch.py"),
                    "--harness",
                    "claude-code",
                    "--event",
                    "PreToolUse",
                    "--group",
                    "shell",
                ],
                input=json.dumps(
                    {
                        "session_id": "subproc-cc-1",
                        "cwd": str(repo),
                        "hook_event_name": "PreToolUse",
                        "tool_name": "Bash",
                        "tool_input": {"command": "git status && git log"},
                    }
                ).encode("utf-8"),
                capture_output=True,
                env=_isolated_env(home),
                check=False,
            )
            self.assertEqual(proc_cc.returncode, 2)
            self.assertEqual(proc_cc.stdout, b"")
            self.assertIn("USO: Simple Bash commands only", proc_cc.stderr.decode("utf-8"))

            comp_file = home / ".aitools" / "logs" / "hook-compliance.jsonl"
            self.assertTrue(comp_file.is_file())
            comp_recs = [json.loads(ln) for ln in comp_file.read_text(encoding="utf-8").splitlines() if ln.strip()]
            self.assertEqual(len(comp_recs), 2)
            self.assertEqual(comp_recs[0]["harness"], "antigravity")
            self.assertEqual(comp_recs[0]["validationOutcome"], "ok")
            self.assertEqual(comp_recs[1]["harness"], "claude-code")
            self.assertEqual(comp_recs[1]["decision"], "deny")
            self.assertEqual(comp_recs[1]["exitCode"], 2)
            self.assertEqual(comp_recs[1]["validationOutcome"], "ok")
            self.assertIsInstance(comp_recs[1]["durationMs"], int)

    def test_dispatch_plain_text_session_start_and_fallback_compliance_accuracy(self) -> None:
        # Critical #1 E2E + Important #7: compliance log records allow + intendedDecision on fallback and captures ingress errors
        def bracket_session_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return HookVerdict(
                hook_id="dash-mock",
                action="allow",
                mode="observe",
                context="[2026-12-30T03:19:25Z] [aitools-dashboard] [info] ready",
            )

        def enforce_deny_hook(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict:
            del event, ctx, config
            return HookVerdict(
                hook_id="deny-mock",
                action="deny",
                mode="enforce",
                reason="blocked",
            )

        self._register_temp_module("_ait_test_bracket_ss", bracket_session_hook)
        self._register_temp_module("_ait_test_enforce_deny", enforce_deny_hook)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            home = root / "home"
            hooks_root = home / ".aitools" / "hooks"
            hooks_root.mkdir(parents=True)
            manifest = {
                "schemaVersion": "2.0",
                "hooks": [
                    {
                        "id": "dash-mock",
                        "module": "_ait_test_bracket_ss",
                        "event": "session_start",
                        "harnesses": ["claude-code"],
                        "mode": {"claude-code": "observe"},
                    },
                    {
                        "id": "deny-mock",
                        "module": "_ait_test_enforce_deny",
                        "event": "pre_tool_use",
                        "capabilities": ["shell"],
                        "harnesses": ["antigravity"],
                        "mode": {"antigravity": "enforce"},
                    },
                ],
            }
            (hooks_root / "hooks-manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

            # 1) Claude Code plain-text SessionStart starting with '[' passes intact
            out_ss = io.StringIO()
            err_ss = io.StringIO()
            rc_ss = dispatch.main(
                ["--harness", "claude-code", "--event", "SessionStart", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b'{"session_id":"s-dash"}'),
                stdout=out_ss,
                stderr=err_ss,
                env=_isolated_env(home),
            )
            self.assertEqual(rc_ss, 0)
            self.assertEqual(out_ss.getvalue(), "[2026-12-30T03:19:25Z] [aitools-dashboard] [info] ready\n")

            # 2) Enforce deny falling back via Step 5 records emitted decision="allow" + intendedDecision="deny"
            out_fb = io.StringIO()
            err_fb = io.StringIO()
            with mock.patch.object(
                AntigravityAdapter,
                "format_output",
                return_value=(0, '{"decision":"deny","badProtoKey":1}\n', ""),
            ):
                rc_fb = dispatch.main(
                    ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                    stdin=io.BytesIO(
                        json.dumps(
                            {"toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}}}
                        ).encode("utf-8")
                    ),
                    stdout=out_fb,
                    stderr=err_fb,
                    env=_isolated_env(home),
                )
            self.assertEqual(rc_fb, 0)
            self.assertEqual(out_fb.getvalue(), '{"decision":"allow"}\n')
            comp_lines = (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()
            fb_rec = json.loads(comp_lines[-1])
            self.assertEqual(fb_rec["validationOutcome"], "fallback")
            self.assertEqual(fb_rec["decision"], "allow")
            self.assertEqual(fb_rec["intendedDecision"], "deny")

            # 3) Corrupt stdin records validationOutcome="fallback" + sanitized error
            out_corrupt = io.StringIO()
            err_corrupt = io.StringIO()
            rc_corrupt = dispatch.main(
                ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(b"{not valid json"),
                stdout=out_corrupt,
                stderr=err_corrupt,
                env=_isolated_env(home),
            )
            self.assertEqual(rc_corrupt, 0)
            self.assertEqual(out_corrupt.getvalue(), '{"decision":"allow"}\n')
            comp_lines = (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()
            corrupt_rec = json.loads(comp_lines[-1])
            self.assertEqual(corrupt_rec["validationOutcome"], "fallback")
            self.assertEqual(corrupt_rec["decision"], "allow")
            self.assertIn("corrupt stdin", corrupt_rec.get("error", ""))

            # 4) adapter.parse_input failure records validationOutcome="fallback" + home-redacted error
            out_pin = io.StringIO()
            err_pin = io.StringIO()
            with mock.patch.object(
                AntigravityAdapter,
                "parse_input",
                side_effect=ValueError(f"bad payload at {home}/foo"),
            ):
                rc_pin = dispatch.main(
                    ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                    stdin=io.BytesIO(b"{}"),
                    stdout=out_pin,
                    stderr=err_pin,
                    env=_isolated_env(home),
                )
            self.assertEqual(rc_pin, 0)
            comp_lines = (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()
            pin_rec = json.loads(comp_lines[-1])
            self.assertEqual(pin_rec["validationOutcome"], "fallback")
            self.assertEqual(pin_rec["decision"], "allow")
            self.assertIn("~/foo", pin_rec.get("error", ""))
            self.assertNotIn(str(home), pin_rec.get("error", ""))

            # 5) Missing/corrupt hooks-manifest.json records validationOutcome="fallback" + error (Minor #6)
            (hooks_root / "hooks-manifest.json").write_text("{corrupt manifest", encoding="utf-8")
            out_man = io.StringIO()
            err_man = io.StringIO()
            rc_man = dispatch.main(
                ["--harness", "antigravity", "--event", "PreToolUse", "--hooks-root", str(hooks_root)],
                stdin=io.BytesIO(
                    json.dumps({"toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}}}).encode("utf-8")
                ),
                stdout=out_man,
                stderr=err_man,
                env=_isolated_env(home),
            )
            self.assertEqual(rc_man, 0)
            self.assertEqual(out_man.getvalue(), '{"decision":"allow"}\n')
            comp_lines = (home / ".aitools" / "logs" / "hook-compliance.jsonl").read_text(encoding="utf-8").splitlines()
            man_rec = json.loads(comp_lines[-1])
            self.assertEqual(man_rec["validationOutcome"], "fallback")
            self.assertIn("manifest load failed", man_rec.get("error", ""))

    def test_pre_emit_validation_latency_under_2ms_budget(self) -> None:
        """Per-dispatch pre-emission validation + compliance log overhead must stay < 2 ms."""
        sample_agy = '{"decision":"deny","reason":"USO: Simple Bash commands only -- do not use &&"}\n'
        sample_cc = (
            '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"'
            + ("Reminder line. " * 60)
            + '"}}\n'
        )
        # Warm-up
        validate_and_sanitize("antigravity", "pre_tool_use", 0, sample_agy, "")
        validate_and_sanitize("claude-code", "pre_tool_use", 0, sample_cc, "")

        samples_ms: list[float] = []
        for idx in range(200):
            t0 = time.perf_counter_ns()
            if idx % 2 == 0:
                res = validate_and_sanitize("antigravity", "pre_tool_use", 0, sample_agy, "")
            else:
                res = validate_and_sanitize("claude-code", "pre_tool_use", 0, sample_cc, "")
            dt_ms = (time.perf_counter_ns() - t0) / 1_000_000.0
            self.assertEqual(res.outcome, "ok")
            samples_ms.append(dt_ms)

        median_ms = statistics.median(samples_ms)
        self.assertLess(
            median_ms,
            2.0,
            f"pre_emit median overhead {median_ms:.3f} ms exceeded 2.0 ms budget",
        )

        # Combined validate_and_sanitize + emit_compliance_log must also stay < 2 ms median
        with tempfile.TemporaryDirectory() as tmp:
            ctx = _make_ctx(Path(tmp).resolve(), harness="antigravity")
            emit_compliance_log(
                ctx=ctx,
                event="pre_tool_use",
                native_event="PreToolUse",
                hook_id="standing-order-guard",
                decision="allow",
                mode="observe",
                validation_outcome="ok",
                exit_code=0,
                duration_ms=0,
            )
            combined_ms: list[float] = []
            for _ in range(100):
                t0 = time.perf_counter_ns()
                res = validate_and_sanitize("antigravity", "pre_tool_use", 0, sample_agy, "", ctx=ctx)
                emit_compliance_log(
                    ctx=ctx,
                    event="pre_tool_use",
                    native_event="PreToolUse",
                    hook_id="standing-order-guard",
                    decision="deny",
                    mode="enforce",
                    validation_outcome=res.outcome,
                    exit_code=res.exit_code,
                    duration_ms=0,
                )
                combined_ms.append((time.perf_counter_ns() - t0) / 1_000_000.0)
            self.assertLess(
                statistics.median(combined_ms),
                2.0,
                f"combined pre_emit + compliance log median {statistics.median(combined_ms):.3f} ms exceeded 2.0 ms",
            )


if __name__ == "__main__":
    unittest.main()
