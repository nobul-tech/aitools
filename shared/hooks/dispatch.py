#!/usr/bin/env python3
"""dispatch.py -- multiplexed CLI entry point for aitools harness-agnostic hooks.

Intent:
    Purpose: Serve as the single Python 3.10+ stdlib CLI invoked by every
    supported AI coding harness for hook events: apply Cursor/Grok/Claude
    compat deduplication (`dedup.py`), parse raw native stdin safely, translate
    via the harness ingress adapter, run manifest-selected hooks under per-hook
    exception isolation (`registry.py`), and emit strict native egress output
    while absorbing `BrokenPipeError` silently (Superpowers #1612 / HAK-1).
    Scope: CLI argument parsing, pipeline orchestration, and BrokenPipeError-safe
    stdout/stderr writing.
    Audience: Native harness hook runners (Claude Code, Antigravity, Cursor,
    Grok TUI, Codex CLI, Gemini CLI), `register-hooks.py`, and tests.

Usage:
    python3 shared/hooks/dispatch.py --harness <id> --event <native_event> [--group <group>] [--hook <id>] [--hooks-root <dir>]
    python3 shared/hooks/dispatch.py --help

Exit status: Determined by the active harness adapter (always 0 on Antigravity
and on BrokenPipeError / dedup no-op; 0 or 2 on Claude Code).
Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from collections.abc import Mapping
from pathlib import Path
from typing import IO, Any

_HOOKS_DIR = str(Path(__file__).resolve().parent)
if _HOOKS_DIR not in sys.path:
    sys.path.insert(0, _HOOKS_DIR)

from ait_hooks.adapters import HarnessAdapter, get_adapter
from ait_hooks.dedup import should_skip_compat_duplicate
from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.lib.pre_emit import fail_open_fallback, validate_and_sanitize
from ait_hooks.registry import load_manifest, run_hooks, select_hooks
from ait_hooks.runtime import (
    build_runtime_context,
    emit_compliance_log,
    log_hook,
    parse_raw_stdin,
)


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="dispatch.py",
        description="Multiplexed event dispatcher for aitools harness-agnostic hooks.",
    )
    parser.add_argument(
        "--harness",
        required=True,
        help="Harness identifier (e.g. claude-code, antigravity, cursor, grok-tui, codex, gemini-cli).",
    )
    parser.add_argument(
        "--event",
        required=True,
        help="Native harness event name (e.g. PreToolUse, SessionStart, Stop).",
    )
    parser.add_argument(
        "--group",
        default=None,
        help="Optional manifest hook group filter.",
    )
    parser.add_argument(
        "--hook",
        default=None,
        help="Optional single manifest hook ID filter.",
    )
    parser.add_argument(
        "--hooks-root",
        default=None,
        help="Directory containing hooks-manifest.json and .deployed-harnesses.json (default: dispatch.py dir).",
    )
    return parser


def _redirect_real_stdout_to_devnull() -> None:
    """Redirect OS fd 1 to os.devnull so CPython shutdown never logs EPIPE to stderr."""
    try:
        stdout_fd = sys.stdout.fileno()
    except (OSError, ValueError, AttributeError):
        return
    try:
        devnull_fd = os.open(os.devnull, os.O_WRONLY)
    except OSError:
        return
    try:
        os.dup2(devnull_fd, stdout_fd)
    except OSError:
        pass
    finally:
        try:
            os.close(devnull_fd)
        except OSError:
            pass


def _write_stdout_safe(out_stream: IO[str], text: str) -> bool:
    """Write and flush stdout, absorbing BrokenPipeError silently (Superpowers #1612).

    Returns True when a BrokenPipeError was caught so the caller can exit 0 silently.
    """
    try:
        if text:
            out_stream.write(text)
        out_stream.flush()
    except BrokenPipeError:
        if out_stream is sys.stdout:
            _redirect_real_stdout_to_devnull()
        return True
    return False


def _write_stderr_safe(err_stream: IO[str], text: str) -> None:
    if not text:
        return
    try:
        err_stream.write(text)
        err_stream.flush()
    except BrokenPipeError:
        pass


def _ensure_utf8_stream(stream: IO[str]) -> None:
    """Ensure default stdio streams emit UTF-8 with LF newlines (prevents Windows cp1252/CRLF drift)."""
    reconfig = getattr(stream, "reconfigure", None)
    if callable(reconfig):
        try:
            reconfig(encoding="utf-8", errors="replace", newline="\n")
        except (OSError, ValueError, AttributeError):
            pass


def _uses_strict_wire_schema(adapter: HarnessAdapter) -> bool:
    """Return True when `adapter` uses a built-in harness wire contract."""
    explicit = getattr(adapter, "strict_wire_schema", None)
    if isinstance(explicit, bool):
        return explicit
    return any(
        cls.__module__.startswith("ait_hooks.adapters.") and cls is not HarnessAdapter
        for cls in type(adapter).__mro__
    )


def _elapsed_ms(start_ns: int) -> int:
    return max(0, (time.monotonic_ns() - start_ns) // 1_000_000)


def main(
    argv: list[str] | None = None,
    *,
    stdin: IO[bytes] | IO[str] | None = None,
    stdout: IO[str] | None = None,
    stderr: IO[str] | None = None,
    env: Mapping[str, str] | None = None,
) -> int:
    """Execute one multiplexed hook dispatch cycle and return the process exit code."""
    parser = _build_parser()
    args = parser.parse_args(argv)
    start_ns = time.monotonic_ns()

    environ = env if env is not None else os.environ
    in_stream = stdin if stdin is not None else getattr(sys.stdin, "buffer", sys.stdin)
    if stdout is None:
        _ensure_utf8_stream(sys.stdout)
        out_stream = sys.stdout
    else:
        out_stream = stdout
    if stderr is None:
        _ensure_utf8_stream(sys.stderr)
        err_stream = sys.stderr
    else:
        err_stream = stderr
    hooks_root = Path(args.hooks_root) if args.hooks_root else Path(__file__).resolve().parent

    # 1. Dedup Gate (HAK-5 / Review Focus #2)
    if should_skip_compat_duplicate(args.harness, environ, hooks_root):
        _write_stdout_safe(out_stream, "{}\n")
        return 0

    # 2. Adapter lookup
    try:
        adapter = get_adapter(args.harness)
    except KeyError:
        ctx_err = build_runtime_context(
            args.harness,
            hooks_root=hooks_root,
            env=environ,
            dispatch_start_ns=start_ns,
        )
        err_msg = f"unknown harness adapter: {args.harness}"
        log_hook("hook-dispatch", "error", err_msg, ctx_err)
        fb_rc, fb_out, fb_err = fail_open_fallback(args.harness, "")
        emit_compliance_log(
            ctx=ctx_err,
            event="",
            native_event=args.event,
            hook_id="",
            decision="allow",
            mode="enforce",
            validation_outcome="fallback",
            exit_code=fb_rc,
            duration_ms=_elapsed_ms(start_ns),
            validation_steps=("step5_fallback",),
            error=err_msg,
        )
        if _write_stdout_safe(out_stream, fb_out):
            return 0
        _write_stderr_safe(err_stream, fb_err)
        return int(fb_rc)

    # 3. Safe stdin parsing (Review Focus #5)
    ingress_err_msg = ""
    raw, parse_err = parse_raw_stdin(in_stream)
    if parse_err is not None:
        ingress_err_msg = f"corrupt stdin for {args.harness}/{args.event}: {parse_err}"
        ctx_err = build_runtime_context(
            args.harness,
            hooks_root=hooks_root,
            env=environ,
            dispatch_start_ns=start_ns,
        )
        log_hook(
            "hook-dispatch",
            "warn",
            ingress_err_msg,
            ctx_err,
        )

    # 4. Ingress Adapter -> CanonicalEvent & RuntimeContext
    try:
        event = adapter.parse_input(raw, args.event, environ)
    except Exception as exc:  # noqa: BLE001 -- fail-open ingress isolation
        ingress_err_msg = (
            f"adapter parse_input failed for {args.harness}/{args.event} "
            f"({type(exc).__name__}): {exc}"
        )
        ctx_err = build_runtime_context(
            args.harness,
            hooks_root=hooks_root,
            env=environ,
            dispatch_start_ns=start_ns,
        )
        log_hook(
            "hook-dispatch",
            "error",
            ingress_err_msg,
            ctx_err,
        )
        event = CanonicalEvent(harness=args.harness, event="pre_tool_use", raw=raw)
        verdict = HookVerdict(hook_id="", action="allow", mode="enforce")
        ctx = ctx_err
    else:
        ctx = build_runtime_context(
            args.harness,
            hooks_root=hooks_root,
            event=event,
            env=environ,
            dispatch_start_ns=start_ns,
        )
        if parse_err is not None:
            verdict = HookVerdict(hook_id="", action="allow", mode="enforce")
        else:
            # 5. Manifest load, hook selection, isolated execution
            manifest: dict[str, Any]
            try:
                manifest = load_manifest(hooks_root)
            except (OSError, ValueError) as exc:
                ingress_err_msg = f"manifest load failed: {exc}"
                log_hook("hook-dispatch", "error", ingress_err_msg, ctx)
                manifest = {"hooks": []}

            entries = select_hooks(manifest, event, group=args.group, hook_id=args.hook)
            verdict = run_hooks(entries, event, ctx)

    # 6. Egress Adapter, 5-step Pre-Emission Validation (RFC-0017 FIG-0017-11),
    #    Compliance Telemetry (REQ-HEN-019), & BrokenPipeError-safe emission
    format_err_msg = ""
    try:
        exit_code, out_text, err_text = adapter.format_output(verdict, event, ctx)
    except Exception as exc:  # noqa: BLE001 -- fail-open egress isolation
        format_err_msg = (
            f"adapter format_output failed for {args.harness}/{args.event} "
            f"({type(exc).__name__}): {exc}"
        )
        log_hook("hook-dispatch", "error", format_err_msg, ctx)
        exit_code, out_text, err_text = fail_open_fallback(args.harness, event.event)

    expect_json: bool | None = None
    if args.harness in ("claude-code", "grok-tui"):
        if event.event in ("pre_compact", "post_compact"):
            expect_json = False
        elif event.event == "session_start":
            style = (
                verdict.metadata.get("claude_style", "")
                if isinstance(verdict.metadata, Mapping)
                else ""
            )
            expect_json = bool(out_text) and (
                event.session_source == "compact" or style == "additional_context"
            )

    pre_result = validate_and_sanitize(
        harness=args.harness,
        event=event.event,
        exit_code=exit_code,
        stdout=out_text,
        stderr=err_text,
        ctx=ctx,
        strict_schema=_uses_strict_wire_schema(adapter),
        expect_json=expect_json,
    )

    is_fallback = bool(ingress_err_msg or format_err_msg or pre_result.outcome == "fallback")
    compliance_outcome = "fallback" if is_fallback else pre_result.outcome
    steps_list = list(pre_result.steps_triggered)
    if (ingress_err_msg or format_err_msg) and "step5_fallback" not in steps_list:
        steps_list.append("step5_fallback")
    compliance_steps = tuple(steps_list)
    compliance_error = ingress_err_msg or format_err_msg or pre_result.error_reason
    emitted_decision = "allow" if is_fallback else verdict.action
    intended_decision = verdict.action if (is_fallback and verdict.action != "allow") else ""

    emit_compliance_log(
        ctx=ctx,
        event=event.event,
        native_event=args.event,
        hook_id=verdict.hook_id,
        decision=emitted_decision,
        mode=verdict.mode,
        validation_outcome=compliance_outcome,
        exit_code=pre_result.exit_code,
        duration_ms=_elapsed_ms(start_ns),
        validation_steps=compliance_steps,
        error=compliance_error,
        intended_decision=intended_decision,
    )

    if _write_stdout_safe(out_stream, pre_result.stdout):
        return 0
    _write_stderr_safe(err_stream, pre_result.stderr)
    return int(pre_result.exit_code)


if __name__ == "__main__":
    sys.exit(main())
