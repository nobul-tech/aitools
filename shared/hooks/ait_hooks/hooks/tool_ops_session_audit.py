"""ait_hooks.hooks.tool_ops_session_audit -- registry-driven SessionEnd verification audit.

Intent:
    Purpose: On main-session `session_end` events, load the deployed tool-ops
    registry from `~/.aitools/registries/tool-ops.json` (programmatic artifact;
    never reads `<project>/registries/` per #196), run `mock-json-pipe`
    verification probes for the active harness against `ctx.hooks_root /
    "dispatch.py"` from a fresh non-git temporary directory (preserving PR #205
    clean-CWD parity across macOS, Linux, and Windows so synthetic probes never
    emit fake `hook_block` events to the repo's `.scratch/session-*/events.jsonl`),
    and append a UTC Z JSONL audit record to `ctx.logs_root /
    "tool-ops-audit.jsonl"` (`~/.aitools/logs/tool-ops-audit.jsonl`, fixing O4).
    Skips Grok Build child `SessionEnd` events (`event.subagent_context_type`).
    Scope: `HOOK_ID`, `evaluate()`. NOT registry governance (`/tool-ops` skill)
    or hook dispatcher (`dispatch.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tempfile
from collections.abc import Mapping
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from ait_hooks.adapters import list_adapters
from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "tool-ops-session-audit"

_DEFAULT_PROBE_TIMEOUT_SEC = 10.0

_HARNESS_KEY_CANDIDATES: dict[str, tuple[str, ...]] = {
    "claude-code": ("claude-code",),
    "antigravity": ("antigravity",),
    "cursor": ("cursor",),
    "grok-tui": ("grok-tui", "grok-build"),
    "grok-build": ("grok-build", "grok-tui"),
}

_LEGACY_TARGET_TO_HOOK_ID: dict[str, str] = {
    "block-claude-code-guide.sh": "blocked-subagent-guard",
    "block-explore-agent.sh": "blocked-subagent-guard",
    "standing-order-guard.sh": "standing-order-guard",
    "delegation-duty-guard.sh": "delegation-duty-guard",
    "glossary-skill-guard.sh": "glossary-skill-guard",
    "sh-file-fixup.sh": "sh-file-fixup",
}

_STRIPPED_PROBE_ENV_KEYS: tuple[str, ...] = (
    "CLAUDE_PROJECT_DIR",
    "CURSOR_PROJECT_DIR",
    "CURSOR_PLUGIN_ROOT",
    "CURSOR_VERSION",
    "GROK_HOOK_EVENT",
    "GROK_SESSION_ID",
    "OPENCODE_SESSION_ID",
    "OPENCODE_CONFIG_DIR",
)


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _resolve_registry_path(ctx: RuntimeContext, config: Mapping[str, Any]) -> Path:
    override = config.get("registry_path")
    if isinstance(override, str) and override.strip():
        return Path(override)
    return ctx.home / ".aitools" / "registries" / "tool-ops.json"


def _resolve_tool_key(harness: str, tools: Mapping[str, Any]) -> str:
    candidates = _HARNESS_KEY_CANDIDATES.get(harness, (harness,))
    for key in candidates:
        if key in tools and isinstance(tools[key], Mapping):
            return key
    return candidates[0] if candidates else harness


def _load_manifest_hooks(hooks_root: Path) -> dict[str, dict[str, Any]]:
    manifest_path = hooks_root / "hooks-manifest.json"
    if not manifest_path.is_file():
        return {}
    try:
        parsed = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, ValueError):
        return {}
    if not isinstance(parsed, dict):
        return {}
    raw_hooks = parsed.get("hooks")
    if not isinstance(raw_hooks, list):
        return {}
    by_id: dict[str, dict[str, Any]] = {}
    for entry in raw_hooks:
        if isinstance(entry, dict):
            hid = entry.get("id")
            if isinstance(hid, str) and hid:
                by_id[hid] = entry
    return by_id


def _manifest_primary_event(entry: Mapping[str, Any] | None) -> str:
    if not entry:
        return ""
    raw_ev = entry.get("event")
    if raw_ev is None:
        raw_ev = entry.get("events")
    if isinstance(raw_ev, str) and raw_ev:
        return raw_ev
    if isinstance(raw_ev, list) and raw_ev and isinstance(raw_ev[0], str):
        return raw_ev[0]
    return ""


def _resolve_probe_harness(
    ver: Mapping[str, Any],
    event_harness: str,
    registered_adapters: set[str],
) -> str:
    explicit = ver.get("harness")
    if isinstance(explicit, str) and explicit.strip():
        return explicit.strip()
    if event_harness in registered_adapters:
        return event_harness
    return "claude-code"


def _build_probe_env(ctx: RuntimeContext, config: Mapping[str, Any]) -> dict[str, str]:
    env: dict[str, str] = dict(os.environ)
    cfg_env = config.get("env")
    if isinstance(cfg_env, Mapping):
        for k, v in cfg_env.items():
            if isinstance(k, str) and isinstance(v, str):
                env[k] = v
    for key in _STRIPPED_PROBE_ENV_KEYS:
        env.pop(key, None)
    env["HOME"] = str(ctx.home)
    env["USERPROFILE"] = str(ctx.home)
    env["AITOOLS_LOG_DIR"] = str(ctx.logs_root)
    env["PYTHONUNBUFFERED"] = "1"
    return env


def _evaluate_case_expectations(
    case: Mapping[str, Any],
    returncode: int,
    stdout_text: str,
    stderr_text: str,
) -> bool:
    if "expectExit" in case:
        exp_exit = case["expectExit"]
        if isinstance(exp_exit, int) and not isinstance(exp_exit, bool):
            if returncode != exp_exit:
                return False

    if "expectStdout" in case:
        exp_out = case["expectStdout"]
        if exp_out is None:
            if stdout_text.strip() != "":
                return False
        elif isinstance(exp_out, str):
            try:
                if re.search(exp_out, stdout_text, re.DOTALL) is None:
                    return False
            except re.error:
                return False

    if "expectStderr" in case:
        exp_err = case["expectStderr"]
        if exp_err is None:
            if stderr_text.strip() != "":
                return False
        elif isinstance(exp_err, str):
            try:
                if re.search(exp_err, stderr_text, re.DOTALL) is None:
                    return False
            except re.error:
                return False

    return True


def _resolve_dispatch_selector(
    ver: Mapping[str, Any],
    manifest_by_id: Mapping[str, Mapping[str, Any]],
) -> tuple[list[str], Mapping[str, Any] | None, bool]:
    """Return `(extra_cli_args, manifest_entry, resolved)` for a verification entry."""
    explicit_hook = ver.get("hook")
    if isinstance(explicit_hook, str) and explicit_hook.strip():
        hid = explicit_hook.strip()
        return ["--hook", hid], manifest_by_id.get(hid), True

    explicit_group = ver.get("group")
    if isinstance(explicit_group, str) and explicit_group.strip():
        return ["--group", explicit_group.strip()], None, True

    target = ver.get("target")
    if not isinstance(target, str) or not target.strip() or target.strip() == "dispatch.py":
        return [], None, True

    target_clean = target.strip()
    if target_clean in manifest_by_id:
        return ["--hook", target_clean], manifest_by_id[target_clean], True

    mapped = _LEGACY_TARGET_TO_HOOK_ID.get(target_clean)
    if mapped and mapped in manifest_by_id:
        return ["--hook", mapped], manifest_by_id[mapped], True

    return [], None, False


def _serialize_case_input(raw_input: Any) -> bytes:
    if isinstance(raw_input, str):
        return raw_input.encode("utf-8")
    return json.dumps(raw_input, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Run deployed tool-ops verification probes from a non-git CWD and log JSONL results."""
    if event.event != "session_end":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    # PR #205 Grok Build subagent SessionEnd filter: skip child sessions immediately.
    if event.subagent_context_type:
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce")

    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}
    registry_path = _resolve_registry_path(ctx, cfg)
    log_lines: list[str] = []

    if not registry_path.is_file():
        log_lines.append(f"tool-ops-session-audit: deployed registry not found: {registry_path}")
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce", log_lines=log_lines)

    try:
        registry_data = json.loads(registry_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, ValueError) as exc:
        log_lines.append(f"tool-ops-session-audit: invalid registry JSON at {registry_path}: {exc}")
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce", log_lines=log_lines)

    if not isinstance(registry_data, dict):
        log_lines.append(f"tool-ops-session-audit: expected JSON object in {registry_path}")
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode="enforce", log_lines=log_lines)

    raw_tools = registry_data.get("tools")
    tools: Mapping[str, Any] = raw_tools if isinstance(raw_tools, Mapping) else {}
    tool_key = _resolve_tool_key(event.harness, tools)
    tool_entry = tools.get(tool_key)
    raw_verifications = tool_entry.get("verifications") if isinstance(tool_entry, Mapping) else []
    verifications = raw_verifications if isinstance(raw_verifications, list) else []

    dispatch_py = ctx.hooks_root / "dispatch.py"
    manifest_by_id = _load_manifest_hooks(ctx.hooks_root)
    registered_adapters = set(list_adapters())
    probe_env = _build_probe_env(ctx, cfg)

    raw_timeout = cfg.get("probe_timeout_sec", _DEFAULT_PROBE_TIMEOUT_SEC)
    probe_timeout = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and not isinstance(raw_timeout, bool) and raw_timeout > 0
        else _DEFAULT_PROBE_TIMEOUT_SEC
    )

    test_pass = 0
    test_fail = 0
    test_skip = 0
    drift_count = 0

    with tempfile.TemporaryDirectory(prefix="aitools-audit-cwd-") as clean_cwd:
        for ver in verifications:
            if not isinstance(ver, Mapping):
                continue
            if ver.get("type") != "mock-json-pipe":
                test_skip += 1
                continue

            cases = ver.get("cases")
            if not isinstance(cases, list) or not cases:
                continue

            if not dispatch_py.is_file():
                drift_count += 1
                test_skip += len(cases)
                log_lines.append(f"tool-ops-session-audit: dispatcher not found: {dispatch_py}")
                continue

            selector_args, manifest_entry, resolved = _resolve_dispatch_selector(ver, manifest_by_id)
            if not resolved:
                drift_count += 1
                test_skip += len(cases)
                log_lines.append(
                    f"tool-ops-session-audit: verification target not deployed in manifest: {ver.get('target')!r}"
                )
                continue

            probe_harness = _resolve_probe_harness(ver, event.harness, registered_adapters)
            default_event = (
                ver.get("event")
                if isinstance(ver.get("event"), str) and ver.get("event")
                else _manifest_primary_event(manifest_entry) or "pre_tool_use"
            )

            for case in cases:
                if not isinstance(case, Mapping):
                    continue
                case_event = (
                    case.get("event")
                    if isinstance(case.get("event"), str) and case.get("event")
                    else default_event
                )
                cmd = [
                    sys.executable,
                    str(dispatch_py),
                    "--harness",
                    probe_harness,
                    "--event",
                    case_event,
                    "--hooks-root",
                    str(ctx.hooks_root),
                    *selector_args,
                ]
                try:
                    stdin_bytes = _serialize_case_input(case.get("input", {}))
                    proc = subprocess.run(
                        cmd,
                        input=stdin_bytes,
                        cwd=clean_cwd,
                        env=probe_env,
                        capture_output=True,
                        timeout=probe_timeout,
                        check=False,
                    )
                    out_text = proc.stdout.decode("utf-8", errors="replace").replace("\r\n", "\n")
                    err_text = proc.stderr.decode("utf-8", errors="replace").replace("\r\n", "\n")
                    if _evaluate_case_expectations(case, proc.returncode, out_text, err_text):
                        test_pass += 1
                    else:
                        test_fail += 1
                except (OSError, subprocess.TimeoutExpired, TypeError, ValueError) as exc:
                    test_fail += 1
                    log_lines.append(
                        f"tool-ops-session-audit: probe failed for target {ver.get('target')!r}: {exc}"
                    )

    record = {
        "timestamp": _utc_now(),
        "harness": event.harness,
        "session_id": event.session_id,
        "tool_key": tool_key,
        "test_pass": test_pass,
        "test_fail": test_fail,
        "test_skip": test_skip,
        "drift_count": drift_count,
    }

    audit_path = ctx.logs_root / "tool-ops-audit.jsonl"
    try:
        ctx.logs_root.mkdir(parents=True, exist_ok=True)
        with open(audit_path, "a", encoding="utf-8", newline="\n") as handle:
            handle.write(json.dumps(record, separators=(",", ":"), ensure_ascii=False) + "\n")
    except OSError as exc:
        log_lines.append(f"tool-ops-session-audit: failed appending to {audit_path}: {exc}")

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="enforce",
        log_lines=log_lines,
    )


__all__ = ["HOOK_ID", "evaluate"]
