"""ait_hooks.registry -- manifest v2 loader, hook filter, and isolated executor.

Intent:
    Purpose: Load `hooks-manifest.json`, filter matching hook entries by
    harness, canonical event, group, capability, hook_id, and enabled state,
    and execute each matching hook (native Python module or bounded subprocess)
    under per-hook exception isolation, `fail_mode` enforcement, central
    observe-mode enforcement, and deterministic verdict merging.
    Scope: `load_manifest`, `select_hooks`, and `run_hooks`. NOT CLI parsing
    (`dispatch.py`), adapter formatting (`adapters/`), or dedup (`dedup.py`).
    Audience: `shared/hooks/dispatch.py`, `scripts/register-hooks.py`, and tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import dataclasses
import importlib
import json
import os
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict, Mode, merge_verdicts
from ait_hooks.runtime import RuntimeContext, emit_telemetry, log_hook, resolve_hook_mode

_MANIFEST_FILENAME = "hooks-manifest.json"
_DEFAULT_SUBPROCESS_TIMEOUT_SEC = 30.0


def load_manifest(hooks_root: Path) -> dict[str, Any]:
    """Load and validate `<hooks_root>/hooks-manifest.json` as a JSON object."""
    manifest_path = Path(hooks_root) / _MANIFEST_FILENAME
    raw_text = manifest_path.read_text(encoding="utf-8")
    parsed = json.loads(raw_text)
    if not isinstance(parsed, dict):
        raise ValueError(f"Expected JSON object in {manifest_path}, got {type(parsed).__name__}")
    return parsed


def _matches_harnesses(entry: Mapping[str, Any], harness: str) -> bool:
    harnesses = entry.get("harnesses")
    if harnesses is None:
        return True
    if isinstance(harnesses, str):
        return harnesses == "*" or harnesses == harness
    if isinstance(harnesses, (list, tuple, set)):
        return "*" in harnesses or harness in harnesses
    return False


def _matches_event(entry: Mapping[str, Any], event_name: str) -> bool:
    entry_event = entry.get("event")
    if entry_event is None:
        entry_event = entry.get("events")
    if entry_event is None:
        return True
    if isinstance(entry_event, str):
        return entry_event == "*" or entry_event == event_name
    if isinstance(entry_event, (list, tuple, set)):
        return "*" in entry_event or event_name in entry_event
    return False


def _matches_capabilities(entry: Mapping[str, Any], capability: str) -> bool:
    caps = entry.get("capabilities")
    if not caps:
        return True
    if isinstance(caps, str):
        return caps == "*" or caps == capability
    if isinstance(caps, (list, tuple, set)):
        return "*" in caps or capability in caps
    return False


def select_hooks(
    manifest: dict[str, Any],
    event: CanonicalEvent,
    group: str | None = None,
    hook_id: str | None = None,
) -> list[dict[str, Any]]:
    """Return manifest hook entries matching `(event, group, hook_id)` in manifest order."""
    raw_hooks = manifest.get("hooks")
    if not isinstance(raw_hooks, list):
        return []

    selected: list[dict[str, Any]] = []
    for entry in raw_hooks:
        if not isinstance(entry, Mapping):
            continue
        if entry.get("enabled", True) is False:
            continue
        if hook_id is not None and entry.get("id") != hook_id:
            continue
        if group is not None and entry.get("group") != group:
            continue
        if not _matches_harnesses(entry, event.harness):
            continue
        if not _matches_event(entry, event.event):
            continue
        if not _matches_capabilities(entry, event.capability):
            continue
        selected.append(dict(entry))
    return selected


def _resolve_subprocess_script(script: str, hooks_root: Path) -> Path:
    """Resolve a subprocess hook script and verify it stays strictly inside `hooks_root`."""
    if not isinstance(script, str) or not script.strip() or "\x00" in script:
        raise ValueError(f"Invalid subprocess script path: {script!r}")

    raw_path = Path(script)
    candidate = raw_path if raw_path.is_absolute() else hooks_root / raw_path
    resolved_root = hooks_root.resolve()
    resolved_cand = candidate.resolve()

    if resolved_cand == resolved_root or not resolved_cand.is_relative_to(resolved_root):
        raise ValueError(f"subprocess hook script escapes hooks_root: {script!r}")
    if not resolved_cand.is_file():
        raise FileNotFoundError(f"subprocess hook script not found: {resolved_cand}")
    return resolved_cand


def _resolve_bash_executable() -> str:
    """Resolve managed Git Bash on Windows (avoiding WSL shim); use `bash` on POSIX."""
    if os.name == "nt":
        for env_key in ("ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"):
            base = os.environ.get(env_key, "")
            if not base:
                continue
            for rel in ("Git\\bin\\bash.exe", "Programs\\Git\\bin\\bash.exe"):
                cand = Path(base) / rel
                if cand.is_file():
                    return str(cand)
    return "bash"


def _build_subprocess_command(script_path: Path) -> list[str]:
    suffix = script_path.suffix.lower()
    if suffix == ".py":
        return [sys.executable, str(script_path)]
    if suffix == ".sh":
        return [_resolve_bash_executable(), str(script_path)]
    return [str(script_path)]


def _subprocess_stdin_bytes(event: CanonicalEvent) -> bytes:
    if event.raw:
        payload: dict[str, Any] = dict(event.raw)
    else:
        payload = {
            "harness": event.harness,
            "event": event.event,
            "session_id": event.session_id,
            "cwd": event.cwd,
            "tool_name": event.native_tool,
            "tool_input": {
                "command": event.command,
                "file_path": event.file_path,
                "prompt": event.prompt,
                "script": event.workflow_script,
                "scriptPath": event.workflow_script_path,
            },
        }
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def _parse_subprocess_output(
    hook_id: str,
    returncode: int,
    stdout_text: str,
    stderr_text: str,
    resolved_mode: Mode | None,
) -> HookVerdict:
    effective_default_mode: Mode = resolved_mode if resolved_mode is not None else "enforce"

    if returncode == 2:
        reason = stderr_text.strip() or stdout_text.strip() or f"Hook {hook_id} blocked execution (exit 2)"
        return HookVerdict(
            hook_id=hook_id,
            action="deny",
            mode=effective_default_mode,
            reason=reason,
            log_lines=[reason] if effective_default_mode == "observe" else [],
        )

    if returncode != 0:
        detail = stderr_text.strip() or stdout_text.strip()
        raise RuntimeError(f"subprocess hook {hook_id} exited with code {returncode}: {detail}")

    stripped = stdout_text.strip()
    if not stripped:
        return HookVerdict(hook_id=hook_id, action="allow", mode=effective_default_mode)

    try:
        parsed = json.loads(stripped)
    except (json.JSONDecodeError, ValueError):
        return HookVerdict(
            hook_id=hook_id,
            action="allow",
            mode=effective_default_mode,
            context=stripped,
        )

    if not isinstance(parsed, dict):
        return HookVerdict(hook_id=hook_id, action="allow", mode=effective_default_mode)

    hso = parsed.get("hookSpecificOutput")
    if isinstance(hso, dict):
        perm = hso.get("permissionDecision")
        add_ctx = hso.get("additionalContext")
        ctx_str = add_ctx if isinstance(add_ctx, str) else ""
        perm_reason = hso.get("permissionDecisionReason")
        reason_str = str(perm_reason) if perm_reason else stderr_text.strip()
        if perm == "deny":
            return HookVerdict(
                hook_id=hook_id,
                action="deny",
                mode=effective_default_mode,
                reason=reason_str,
                context=ctx_str,
                metadata={"claude_style": "permission_decision"},
            )
        if perm == "ask":
            return HookVerdict(
                hook_id=hook_id,
                action="ask",
                mode=effective_default_mode,
                reason=reason_str,
                context=ctx_str,
            )
        if ctx_str:
            return HookVerdict(
                hook_id=hook_id,
                action="allow",
                mode=resolved_mode if resolved_mode is not None else "observe",
                context=ctx_str,
            )

    for ctx_key in ("additionalContext", "additional_context"):
        val = parsed.get(ctx_key)
        if isinstance(val, str) and val:
            return HookVerdict(
                hook_id=hook_id,
                action="allow",
                mode=resolved_mode if resolved_mode is not None else "observe",
                context=val,
            )

    decision = parsed.get("decision")
    if decision in ("deny", "block"):
        return HookVerdict(
            hook_id=hook_id,
            action="deny",
            mode=effective_default_mode,
            reason=str(parsed.get("reason") or stderr_text.strip()),
        )
    if decision == "continue":
        return HookVerdict(
            hook_id=hook_id,
            action="continue",
            mode=effective_default_mode,
            reason=str(parsed.get("reason") or ""),
        )

    return HookVerdict(hook_id=hook_id, action="allow", mode=effective_default_mode)


def _run_subprocess_hook(
    hook_id: str,
    entry: Mapping[str, Any],
    event: CanonicalEvent,
    ctx: RuntimeContext,
    resolved_mode: Mode | None,
) -> HookVerdict:
    script = entry.get("script")
    if not isinstance(script, str):
        raise ValueError(f"Subprocess hook {hook_id} missing 'script' string")

    script_path = _resolve_subprocess_script(script, ctx.hooks_root)
    cmd = _build_subprocess_command(script_path)
    raw_timeout = entry.get("timeout_sec", _DEFAULT_SUBPROCESS_TIMEOUT_SEC)
    timeout_sec = (
        float(raw_timeout)
        if isinstance(raw_timeout, (int, float)) and not isinstance(raw_timeout, bool) and raw_timeout > 0
        else _DEFAULT_SUBPROCESS_TIMEOUT_SEC
    )

    cwd_str: str | None = None
    if event.cwd:
        cwd_path = Path(event.cwd)
        if cwd_path.is_dir():
            cwd_str = str(cwd_path)

    proc = subprocess.run(
        cmd,
        input=_subprocess_stdin_bytes(event),
        capture_output=True,
        timeout=timeout_sec,
        cwd=cwd_str,
        check=False,
    )
    stdout_text = proc.stdout.decode("utf-8", errors="replace").replace("\r\n", "\n")
    stderr_text = proc.stderr.decode("utf-8", errors="replace").replace("\r\n", "\n")
    return _parse_subprocess_output(hook_id, proc.returncode, stdout_text, stderr_text, resolved_mode)


def _run_python_hook(
    hook_id: str,
    entry: Mapping[str, Any],
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    module_name = entry.get("module")
    if not isinstance(module_name, str) or not module_name.strip():
        raise ValueError(f"Python hook {hook_id} missing 'module' string")
    mod = importlib.import_module(module_name)
    evaluate_fn = getattr(mod, "evaluate", None)
    if not callable(evaluate_fn):
        raise AttributeError(f"Module {module_name!r} does not expose callable evaluate()")
    verdict = evaluate_fn(event, ctx, config)
    if not isinstance(verdict, HookVerdict):
        raise TypeError(
            f"Hook {hook_id} evaluate() returned {type(verdict).__name__}, expected HookVerdict"
        )
    return verdict


def run_hooks(
    entries: list[dict[str, Any]],
    event: CanonicalEvent,
    ctx: RuntimeContext,
) -> HookVerdict:
    """Execute matching hooks under per-hook isolation and return a merged HookVerdict.

    - Isolates exceptions per hook, logging failures to `hook-dispatch.log`.
    - `fail_mode == "closed"` converts a hook exception into an enforce `deny`.
    - `fail_mode == "open"` (default) logs and skips the failing hook so sibling
      hooks still execute and their verdicts are preserved.
    - When `mode` is explicitly present on the manifest entry, resolves it via
      `resolve_hook_mode(entry, event.harness)`, passes it in `config["mode"]`,
      and downgrades any `deny(enforce)` verdict to `mode="observe"` when the
      resolved mode is `"observe"`.
    """
    if not entries:
        return HookVerdict(hook_id="", action="allow", mode="enforce")

    verdicts: list[HookVerdict] = []

    for entry in entries:
        hook_id = str(entry.get("id") or entry.get("module") or entry.get("script") or "unknown")
        fail_mode = "closed" if entry.get("fail_mode") == "closed" else "open"

        resolved_mode: Mode | None = None
        if "mode" in entry and entry["mode"] is not None:
            resolved_mode = resolve_hook_mode(entry, event.harness)

        raw_cfg = entry.get("config")
        config: dict[str, Any] = dict(raw_cfg) if isinstance(raw_cfg, Mapping) else {}
        if resolved_mode is not None:
            config["mode"] = resolved_mode

        try:
            runner = entry.get("runner", "python")
            if runner == "subprocess":
                verdict = _run_subprocess_hook(hook_id, entry, event, ctx, resolved_mode)
            else:
                verdict = _run_python_hook(hook_id, entry, event, ctx, config)

            if not verdict.hook_id:
                verdict = dataclasses.replace(verdict, hook_id=hook_id)
            if resolved_mode == "observe" and verdict.action == "deny" and verdict.mode == "enforce":
                obs_logs = list(verdict.log_lines)
                if not obs_logs and verdict.reason:
                    obs_logs.append(verdict.reason)
                verdict = dataclasses.replace(verdict, mode="observe", log_lines=obs_logs)

            if verdict.log_lines:
                log_level = "warn" if verdict.action == "deny" else "info"
                for line in verdict.log_lines:
                    log_hook(verdict.hook_id or hook_id, log_level, line, ctx)

            verdicts.append(verdict)
        except Exception as exc:  # noqa: BLE001 -- per-hook fault isolation (Review Focus #5)
            log_hook(
                "hook-dispatch",
                "error",
                f"hook {hook_id} failed ({type(exc).__name__}): {exc}",
                ctx,
            )
            if fail_mode == "closed":
                verdicts.append(
                    HookVerdict(
                        hook_id=hook_id,
                        action="deny",
                        mode="enforce",
                        reason=f"Hook {hook_id} failed closed ({type(exc).__name__}): {exc}",
                    )
                )

    merged = merge_verdicts(verdicts)
    if merged.telemetry:
        emit_telemetry(merged.telemetry, ctx)
    return merged


__all__ = ["load_manifest", "run_hooks", "select_hooks"]
