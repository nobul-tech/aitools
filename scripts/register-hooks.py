#!/usr/bin/env python3
"""register-hooks.py -- cross-platform manifest-driven multi-harness hook registration engine.

Intent:
    Purpose: Read deployed `hooks-manifest.json` (v2.0), validate an absolute
    non-shim Python 3.10+ interpreter, auto-detect installed Tier-1 harnesses
    (or register an explicit harness list), perform read-then-merge with
    backup-before-write and post-write JSON validation on each target harness's
    native hook config, migrate retired/migrated legacy files from
    `~/.claude/hooks/` while preserving user-created hooks, write
    `<hooks-root>/.deployed-harnesses.json`, and emit a structured JSON summary
    for `setup-user-hooks.{sh,ps1}` to log through `aitools-lib`.
    Scope: Pure Python 3.10+ stdlib registration engine (deployed to
    `~/.aitools/bin/register-hooks.py`). NOT interactive reverse-discovery
    menus or `aitools-lib` summary rendering (`scripts/setup-user-hooks.*`).
    Audience: `scripts/setup-user-hooks.{sh,ps1}`, tests, and maintainers.

Managed fields (read-then-merge; all other keys and user hooks preserved):
    - Claude Code (`~/.claude/settings.json`): aitools-managed command handlers
      inside `hooks.<Event>[]` (identified by `dispatch.py` or manifest
      `retired[]`/`migrated_legacy[]` filenames).
    - Antigravity (`~/.gemini/config/hooks.json`, single global target per
      RFI 1d6c-19): top-level `aitools-*` hook groups only. NEVER creates
      `~/.gemini/config` when absent, NEVER writes plugin-root `hooks.json`,
      and NEVER touches `config.json` or `mcp_config.json`.
    - Cursor (`~/.cursor/hooks.json`): `version` and aitools-managed entries
      inside `hooks.<event>[]`.
    - OpenCode V2 (`~/.config/opencode/plugins/aitools/{index.ts,package.json}`,
      `registrationMode: "plugin-ts"`): thin strictly-async TypeScript plugin
      package auto-discovered by OpenCode V2. NEVER creates
      `~/.config/opencode` or `~/.opencode/`, NEVER mutates
      `~/.config/opencode/opencode.json(c)`, and stores update backups outside
      `plugins/` under `~/.aitools/backups/opencode-plugin/`.
    - Grok TUI (`~/.grok/hooks/aitools.json`, Tier-2 opt-in): aitools-managed
      command handlers inside `hooks.<Event>[]`.
    - Codex CLI (`$CODEX_HOME/hooks.json` or `~/.codex/hooks.json`, Tier-2
      opt-in): `description` (when absent) and aitools-managed command/
      `commandWindows` handlers inside `hooks.<Event>[]`.
    - Gemini CLI (`~/.gemini/settings.json`, Tier-2 opt-in): aitools-managed
      command handlers inside `hooks.<Event>[]` with millisecond timeouts.
    - Legacy `~/.claude/hooks/`: backs up and removes ONLY filenames listed in
      manifest `retired[]` and `migrated_legacy[]`; preserves all other files.
    - `<hooks-root>/.deployed-harnesses.json`: sole owner (overwrites atomically).

Preserved:
    - All non-hook top-level keys in every harness config file.
    - All user-authored hook handlers and user-created scripts in `~/.claude/hooks/`.
    - `~/.gemini/config/config.json` and `~/.gemini/config/mcp_config.json`.

Usage:
    python3 scripts/register-hooks.py --hooks-root <dir> [--python <exe>]
        [--harnesses auto|csv] [--dry-run] [--force] [--summary-file <path>]
        [--platform posix|macos|linux|windows] [--help]

Exit status: 0 on success (warnings possible), 1 on validation/config/write errors.
Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
Safe to re-run: identical normalized configs are reported as `verified` without rewriting.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from collections.abc import Mapping
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

MAX_FILE_BACKUPS = 20
MAX_DIR_BACKUPS = 5
_DEPLOYED_HARNESSES_FILENAME = ".deployed-harnesses.json"
_MANIFEST_FILENAME = "hooks-manifest.json"
_MIN_PYTHON_VERSION = (3, 10)
_TIER1_AUTO_ORDER = ("claude-code", "antigravity", "cursor", "opencode")
_FORBIDDEN_PLUGIN_TS_CALL = "spawnSync"
_USER_ACTION_REMINDERS: dict[str, str] = {
    "codex": "codex: run /hooks in Codex CLI to review and trust the updated hooks config",
    "grok-tui": "grok-tui: run /hooks-trust in Grok TUI (or launch with --trust) if enabling project hooks",
}
_SHIM_SEGMENT_RE = re.compile(r"(?:^|/)(?:windowsapps|system32|sysnative)(?:/|$)", re.IGNORECASE)
_WIN_DRIVE_RE = re.compile(r"^[A-Za-z]:[\\/]")
_BAK_SUFFIX_RE = re.compile(r"\.bak\.\d{4}-\d{2}-\d{2}T\d{6}Z(?:\.\d+)?$")
_BAK_ANY_RE = re.compile(r"\.bak\.", re.IGNORECASE)


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _utc_backup_stamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")


def _default_platform() -> str:
    if os.name == "nt" or sys.platform.startswith("win"):
        return "windows"
    if sys.platform == "darwin":
        return "macos"
    return "linux"


def _resolve_home(env: Mapping[str, str], *, is_windows: bool | None = None) -> Path:
    win = (os.name == "nt") if is_windows is None else is_windows
    keys = ("USERPROFILE", "HOME") if win else ("HOME", "USERPROFILE")
    for key in keys:
        raw = env.get(key)
        if raw and raw.strip():
            return Path(raw.strip())
    return Path.home()


def _antigravity_config_dir(home: Path, env: Mapping[str, str]) -> Path:
    override = env.get("AITOOLS_ANTIGRAVITY_CONFIG_DIR", "").strip()
    if override:
        return Path(override)
    return home / ".gemini" / "config"


def _opencode_config_dir(home: Path, env: Mapping[str, str]) -> Path:
    override = env.get("OPENCODE_CONFIG_DIR", "").strip()
    if override:
        return Path(override)
    return home / ".config" / "opencode"


def _is_shim_path(path_str: str) -> bool:
    norm = path_str.replace("\\", "/")
    return _SHIM_SEGMENT_RE.search(norm) is not None


def _is_absolute_path_str(path_str: str) -> bool:
    return os.path.isabs(path_str) or (_WIN_DRIVE_RE.match(path_str) is not None)


def validate_python_executable(python_exe: str) -> tuple[str | None, str | None]:
    """Validate that `python_exe` is an absolute, non-shim Python >= 3.10 binary.

    Returns `(resolved_abs_path, None)` on success or `(None, error_message)` on failure.
    Explicitly rejects Windows Store / system shims (`WindowsApps`, `System32`,
    `Sysnative` across both `/` and `\\`, case-insensitive) on both the provided
    path and its resolved realpath.
    """
    if not isinstance(python_exe, str) or not python_exe.strip():
        return None, "python executable path is empty"

    raw = python_exe.strip()
    if _is_shim_path(raw):
        return None, f"rejected Windows shim python path: {raw}"

    if not _is_absolute_path_str(raw):
        return None, f"python executable must be an absolute path (got {raw!r})"

    exe_path = Path(raw)
    try:
        exists_file = exe_path.is_file()
    except OSError as exc:
        return None, f"cannot stat python executable {raw}: {exc}"
    if not exists_file:
        return None, f"python executable not found: {raw}"

    try:
        real_str = os.path.realpath(raw)
    except OSError as exc:
        return None, f"cannot resolve python executable {raw}: {exc}"
    if _is_shim_path(real_str):
        return None, f"rejected Windows shim python target: {raw} -> {real_str}"

    abs_path = os.path.abspath(raw)
    try:
        proc = subprocess.run(
            [abs_path, "-c", "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')"],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return None, f"failed to probe python version for {abs_path}: {exc}"

    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        return None, f"python version probe failed for {abs_path} (exit {proc.returncode}): {detail}"

    ver_text = proc.stdout.strip().splitlines()[-1].strip() if proc.stdout.strip() else ""
    parts = ver_text.split(".")
    if len(parts) < 2 or not parts[0].isdigit() or not parts[1].isdigit():
        return None, f"unexpected python version output from {abs_path}: {ver_text!r}"

    ver_tuple = (int(parts[0]), int(parts[1]))
    if ver_tuple < _MIN_PYTHON_VERSION:
        return (
            None,
            f"python >= {_MIN_PYTHON_VERSION[0]}.{_MIN_PYTHON_VERSION[1]} required, "
            f"found {ver_tuple[0]}.{ver_tuple[1]} at {abs_path}",
        )

    return abs_path, None


def _prune_file_backups(target: Path, max_keep: int = MAX_FILE_BACKUPS) -> list[str]:
    """Prune oldest `<target.name>.bak.<UTC>` backups, keeping at most `max_keep`."""
    warnings: list[str] = []
    prefix = f"{target.name}.bak."
    try:
        candidates = [
            entry
            for entry in target.parent.iterdir()
            if entry.name.startswith(prefix)
            and _BAK_SUFFIX_RE.search(entry.name) is not None
            and not entry.is_symlink()
            and entry.is_file()
        ]
    except OSError as exc:
        return [f"cannot list backups for {target}: {exc}"]

    candidates.sort(key=lambda p: p.name)
    excess = len(candidates) - max_keep
    if excess <= 0:
        return warnings

    for old in candidates[:excess]:
        try:
            old.unlink()
        except FileNotFoundError:
            pass
        except OSError as exc:
            warnings.append(f"cannot prune old backup {old}: {exc}")
    return warnings


def _backup_file(target: Path) -> tuple[Path | None, list[str]]:
    """Create `<target>.bak.<UTC>` before modifying `target`, pruning > MAX_FILE_BACKUPS.

    Backup failures are non-fatal per config-file-safety.md: returns `(None, warnings)`.
    """
    warnings: list[str] = []
    if not target.exists() and not target.is_symlink():
        return None, warnings

    stamp = _utc_backup_stamp()
    bak = target.parent / f"{target.name}.bak.{stamp}"
    seq = 1
    while bak.exists() or bak.is_symlink():
        bak = target.parent / f"{target.name}.bak.{stamp}.{seq}"
        seq += 1

    try:
        shutil.copy2(target, bak)
    except OSError as exc:
        warnings.append(f"backup failed for {target}: {exc}")
        return None, warnings

    warnings.extend(_prune_file_backups(target, MAX_FILE_BACKUPS))
    return bak, warnings


def _atomic_write_json(
    target: Path,
    payload: Mapping[str, Any],
    required_keys: list[str],
    *,
    backup_path: Path | None = None,
) -> str | None:
    """Atomically write UTF-8 LF JSON and validate written file and required keys.

    Restores `backup_path` if post-write validation fails. Returns error string or None.
    """
    serialized = json.dumps(payload, indent=2, ensure_ascii=False) + "\n"
    tmp_path = target.parent / f".{target.name}.tmp.{os.getpid()}"
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        with tmp_path.open("w", encoding="utf-8", newline="\n") as handle:
            handle.write(serialized)
        os.replace(tmp_path, target)
    except OSError as exc:
        try:
            if tmp_path.exists():
                tmp_path.unlink()
        except OSError:
            pass
        return f"failed to write {target}: {exc}"

    # Post-write validation (config-file-safety.md)
    validation_err: str | None = None
    try:
        re_read = target.read_text(encoding="utf-8")
        if not re_read.strip():
            validation_err = f"post-write validation failed: {target} is empty"
        else:
            parsed = json.loads(re_read)
            if not isinstance(parsed, dict):
                validation_err = f"post-write validation failed: {target} is not a JSON object"
            else:
                missing = [k for k in required_keys if k not in parsed]
                if missing:
                    validation_err = (
                        f"post-write validation failed: {target} missing required keys: "
                        f"{', '.join(missing)}"
                    )
    except (OSError, json.JSONDecodeError, ValueError) as exc:
        validation_err = f"post-write validation failed for {target}: {exc}"

    if validation_err is not None and backup_path is not None and backup_path.is_file():
        try:
            shutil.copy2(backup_path, target)
        except OSError as restore_exc:
            validation_err = f"{validation_err} (restore from {backup_path} also failed: {restore_exc})"

    return validation_err


def _collect_managed_filenames(manifest: Mapping[str, Any]) -> set[str]:
    """Derive all managed legacy/retired hook filenames exclusively from manifest v2."""
    names: set[str] = set()
    for list_key in ("retired", "migrated_legacy"):
        items = manifest.get(list_key)
        if isinstance(items, list):
            for item in items:
                if isinstance(item, str) and item.strip():
                    names.add(Path(item.strip()).name.lower())

    hooks = manifest.get("hooks")
    if isinstance(hooks, list):
        for entry in hooks:
            if isinstance(entry, Mapping):
                script = entry.get("script")
                if isinstance(script, str) and script.strip():
                    names.add(Path(script.strip()).name.lower())
    return names


def _is_aitools_command(command: Any, managed_filenames: set[str]) -> bool:
    """Return True iff `command` invokes `dispatch.py` or a manifest-listed legacy filename."""
    if not isinstance(command, str) or not command.strip():
        return False

    norm = command.replace("\\", "/").lower()
    if "dispatch.py" in norm and ("--harness" in norm or "hooks/dispatch.py" in norm):
        return True

    for fname in managed_filenames:
        pattern = r"(?<![a-z0-9_.-])" + re.escape(fname) + r"(?![a-z0-9_.-])"
        if re.search(pattern, norm) is not None:
            return True
    return False


def _is_aitools_handler(handler: Any, managed_filenames: set[str]) -> bool:
    """Return True if a grouped handler object is aitools-managed via command or commandWindows."""
    if not isinstance(handler, Mapping):
        return False
    return _is_aitools_command(handler.get("command"), managed_filenames) or _is_aitools_command(
        handler.get("commandWindows"), managed_filenames
    )


def _merge_claude_or_grouped_config(
    existing: Mapping[str, Any],
    generated: Mapping[str, Any],
    managed_filenames: set[str],
) -> dict[str, Any]:
    """Read-then-merge for Claude Code / grouped-handler settings.json schemas."""
    merged: dict[str, Any] = dict(existing)
    if "description" not in merged and isinstance(generated.get("description"), str):
        merged["description"] = generated["description"]

    existing_hooks = existing.get("hooks")
    existing_map: Mapping[str, Any] = existing_hooks if isinstance(existing_hooks, Mapping) else {}
    gen_hooks = generated.get("hooks")
    gen_map: Mapping[str, Any] = gen_hooks if isinstance(gen_hooks, Mapping) else {}

    merged_hooks: dict[str, Any] = {}

    for event_name, groups in existing_map.items():
        if not isinstance(groups, list):
            merged_hooks[event_name] = groups
            continue
        kept_groups: list[Any] = []
        for group_obj in groups:
            if not isinstance(group_obj, Mapping):
                kept_groups.append(group_obj)
                continue
            handlers = group_obj.get("hooks")
            if not isinstance(handlers, list):
                kept_groups.append(dict(group_obj))
                continue
            kept_handlers = [
                h
                for h in handlers
                if not _is_aitools_handler(h, managed_filenames)
            ]
            if kept_handlers:
                new_group = dict(group_obj)
                new_group["hooks"] = kept_handlers
                kept_groups.append(new_group)
        if kept_groups:
            merged_hooks[event_name] = kept_groups

    for event_name, gen_groups in gen_map.items():
        if not isinstance(gen_groups, list):
            continue
        existing_list = merged_hooks.get(event_name)
        if isinstance(existing_list, list):
            merged_hooks[event_name] = existing_list + list(gen_groups)
        else:
            merged_hooks[event_name] = list(gen_groups)

    merged["hooks"] = merged_hooks
    return merged


def _merge_antigravity_config(
    existing: Mapping[str, Any],
    generated: Mapping[str, Any],
    managed_filenames: set[str],
) -> dict[str, Any]:
    """Read-then-merge for Antigravity global hooks.json (top-level named hook keys)."""
    merged: dict[str, Any] = {}
    for key, val in existing.items():
        if isinstance(key, str) and key.startswith("aitools-"):
            continue
        # Preserve all user-authored named hook entries untouched.
        if isinstance(val, Mapping) and _antigravity_entry_is_only_aitools(val, managed_filenames):
            continue
        merged[key] = val

    for key, val in generated.items():
        merged[key] = val
    return merged


def _antigravity_entry_is_only_aitools(
    entry: Mapping[str, Any],
    managed_filenames: set[str],
) -> bool:
    """Return True if a non-`aitools-*` Antigravity entry contains commands and all are aitools."""
    found_any = False
    for k, v in entry.items():
        if k == "enabled" or not isinstance(v, list):
            continue
        for item in v:
            if isinstance(item, Mapping):
                if "command" in item:
                    found_any = True
                    if not _is_aitools_command(item.get("command"), managed_filenames):
                        return False
                elif isinstance(item.get("hooks"), list):
                    for h in item["hooks"]:
                        if isinstance(h, Mapping) and "command" in h:
                            found_any = True
                            if not _is_aitools_command(h.get("command"), managed_filenames):
                                return False
    return found_any


def _merge_cursor_config(
    existing: Mapping[str, Any],
    generated: Mapping[str, Any],
    managed_filenames: set[str],
) -> dict[str, Any]:
    """Read-then-merge for Cursor ~/.cursor/hooks.json (`version: 1`, flat handler arrays)."""
    merged: dict[str, Any] = {}
    if "version" not in existing:
        merged["version"] = generated.get("version", 1)
    for k, v in existing.items():
        merged[k] = v

    existing_hooks = existing.get("hooks")
    existing_map: Mapping[str, Any] = existing_hooks if isinstance(existing_hooks, Mapping) else {}
    gen_hooks = generated.get("hooks")
    gen_map: Mapping[str, Any] = gen_hooks if isinstance(gen_hooks, Mapping) else {}

    merged_hooks: dict[str, Any] = {}
    for event_name, handlers in existing_map.items():
        if not isinstance(handlers, list):
            merged_hooks[event_name] = handlers
            continue
        kept = [
            h
            for h in handlers
            if not (isinstance(h, Mapping) and _is_aitools_command(h.get("command"), managed_filenames))
        ]
        if kept:
            merged_hooks[event_name] = kept

    for event_name, gen_handlers in gen_map.items():
        if not isinstance(gen_handlers, list):
            continue
        existing_list = merged_hooks.get(event_name)
        if isinstance(existing_list, list):
            merged_hooks[event_name] = existing_list + list(gen_handlers)
        else:
            merged_hooks[event_name] = list(gen_handlers)

    merged["hooks"] = merged_hooks
    return merged


def _merge_config(
    harness_id: str,
    existing: Mapping[str, Any],
    generated: Mapping[str, Any],
    managed_filenames: set[str],
) -> tuple[dict[str, Any], list[str]]:
    if harness_id == "antigravity":
        return (
            _merge_antigravity_config(existing, generated, managed_filenames),
            list(generated.keys()),
        )
    if harness_id == "cursor":
        return (
            _merge_cursor_config(existing, generated, managed_filenames),
            ["version", "hooks"],
        )
    return (
        _merge_claude_or_grouped_config(existing, generated, managed_filenames),
        ["hooks"],
    )


def _expand_manifest_path(raw_template: str, home: Path) -> Path:
    text = raw_template.strip()
    if text.startswith("~/") or text == "~":
        rel = text[2:] if text.startswith("~/") else ""
        return home / rel if rel else home
    if text.upper().startswith("%USERPROFILE%\\") or text.upper().startswith("%USERPROFILE%/"):
        rel = text[len("%USERPROFILE%") + 1 :].replace("\\", "/")
        return home / rel
    return Path(text)


def _resolve_registration_mode(
    harness_id: str,
    manifest: Mapping[str, Any],
    adapter: Any,
) -> str:
    harnesses = manifest.get("harnesses")
    if isinstance(harnesses, Mapping):
        spec = harnesses.get(harness_id)
        if isinstance(spec, Mapping):
            raw_mode = spec.get("registrationMode")
            if isinstance(raw_mode, str) and raw_mode.strip():
                return raw_mode.strip().lower()
    adapter_mode = getattr(adapter, "registration_mode", "json-config")
    return str(adapter_mode).strip().lower() if adapter_mode else "json-config"


def _prune_dir_backups(backup_root: Path, dir_name: str, max_keep: int = MAX_DIR_BACKUPS) -> list[str]:
    """Prune oldest `<dir_name>.bak.<UTC>` backup directories, keeping at most `max_keep`."""
    warnings: list[str] = []
    prefix = f"{dir_name}.bak."
    try:
        candidates = [
            entry
            for entry in backup_root.iterdir()
            if entry.name.startswith(prefix)
            and _BAK_SUFFIX_RE.search(entry.name) is not None
            and not entry.is_symlink()
            and entry.is_dir()
        ]
    except OSError as exc:
        return [f"cannot list plugin backups in {backup_root}: {exc}"]

    candidates.sort(key=lambda p: p.name)
    excess = len(candidates) - max_keep
    if excess <= 0:
        return warnings

    for old in candidates[:excess]:
        try:
            shutil.rmtree(old)
        except FileNotFoundError:
            pass
        except OSError as exc:
            warnings.append(f"cannot prune old plugin backup {old}: {exc}")
    return warnings


def _backup_plugin_dir(
    plugin_dir: Path,
    harness_id: str,
    home: Path,
) -> tuple[Path | None, list[str]]:
    """Back up an existing plugin directory OUTSIDE `plugins/` under `~/.aitools/backups/<harness>-plugin/`."""
    warnings: list[str] = []
    if not plugin_dir.is_dir():
        return None, warnings

    backup_root = home / ".aitools" / "backups" / f"{harness_id}-plugin"
    try:
        backup_root.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        warnings.append(f"{harness_id}: cannot create backup directory {backup_root}: {exc}")
        return None, warnings

    stamp = _utc_backup_stamp()
    bak_dir = backup_root / f"{plugin_dir.name}.bak.{stamp}"
    seq = 1
    while bak_dir.exists() or bak_dir.is_symlink():
        bak_dir = backup_root / f"{plugin_dir.name}.bak.{stamp}.{seq}"
        seq += 1

    try:
        shutil.copytree(plugin_dir, bak_dir, symlinks=True)
    except OSError as exc:
        warnings.append(f"{harness_id}: plugin backup failed for {plugin_dir}: {exc}")
        return None, warnings

    warnings.extend(_prune_dir_backups(backup_root, plugin_dir.name, MAX_DIR_BACKUPS))
    return bak_dir, warnings


def _validate_plugin_file_content(rel_path: str, content: str, harness_id: str) -> str | None:
    """Validate generated or written plugin file content (non-empty, JSON, zero forbidden sync spawn)."""
    if not isinstance(content, str) or not content.strip():
        return f"{harness_id}: plugin file {rel_path!r} is empty"
    suffix = Path(rel_path).suffix.lower()
    if suffix in (".ts", ".js", ".mts", ".mjs"):
        if _FORBIDDEN_PLUGIN_TS_CALL in content or _FORBIDDEN_PLUGIN_TS_CALL.lower() in content.lower():
            return (
                f"{harness_id}: plugin file {rel_path!r} contains forbidden blocking "
                f"{_FORBIDDEN_PLUGIN_TS_CALL} call"
            )
        if "Plugin.define" not in content:
            return f"{harness_id}: plugin file {rel_path!r} missing required Plugin.define entrypoint"
    elif suffix == ".json":
        try:
            parsed = json.loads(content)
        except (json.JSONDecodeError, ValueError) as exc:
            return f"{harness_id}: plugin file {rel_path!r} is invalid JSON: {exc}"
        if not isinstance(parsed, dict):
            return f"{harness_id}: plugin file {rel_path!r} must be a JSON object"
    return None


def _safe_plugin_relpath(rel_path: str) -> Path | None:
    """Validate that `rel_path` is a clean relative path that cannot escape the plugin dir."""
    if not isinstance(rel_path, str) or not rel_path.strip() or "\x00" in rel_path:
        return None
    norm = rel_path.replace("\\", "/").strip()
    if norm.startswith("/") or _WIN_DRIVE_RE.match(norm) is not None:
        return None
    parts = [p for p in norm.split("/") if p]
    if not parts or any(p in (".", "..") for p in parts):
        return None
    return Path(*parts)


def _atomic_write_text(target: Path, content: str) -> str | None:
    """Atomically write UTF-8 LF text to `target`. Returns error string or None."""
    tmp_path = target.parent / f".{target.name}.tmp.{os.getpid()}"
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        with tmp_path.open("w", encoding="utf-8", newline="\n") as handle:
            handle.write(content)
        os.replace(tmp_path, target)
    except OSError as exc:
        try:
            if tmp_path.exists():
                tmp_path.unlink()
        except OSError:
            pass
        return f"failed to write {target}: {exc}"
    return None


def _register_plugin_ts(
    harness_id: str,
    adapter: Any,
    manifest: Mapping[str, Any],
    hooks_root: Path,
    validated_py: str,
    platform_name: str,
    config_path: Path,
    home: Path,
    *,
    dry_run: bool,
    summary: dict[str, Any],
) -> bool:
    """Deploy a `registrationMode: "plugin-ts"` harness plugin package via `adapter.generate_files()`."""
    plugin_dir = config_path.parent
    if plugin_dir.is_symlink():
        summary["errors"].append(
            f"{harness_id}: refusing to deploy plugin through symlinked directory {plugin_dir}"
        )
        summary["harnesses"][harness_id] = {
            "status": "error",
            "config_path": str(config_path),
            "backup_path": None,
        }
        return False
    try:
        generated_files = adapter.generate_files(manifest, hooks_root, validated_py, platform_name)
    except Exception as exc:  # noqa: BLE001 -- surface adapter error cleanly
        summary["errors"].append(f"{harness_id}: adapter.generate_files failed: {exc}")
        summary["harnesses"][harness_id] = {
            "status": "error",
            "config_path": str(config_path),
            "backup_path": None,
        }
        return False

    if not isinstance(generated_files, Mapping) or not generated_files:
        summary["errors"].append(f"{harness_id}: adapter.generate_files returned no files")
        summary["harnesses"][harness_id] = {
            "status": "error",
            "config_path": str(config_path),
            "backup_path": None,
        }
        return False

    validated_map: list[tuple[str, Path, str]] = []
    for raw_rel, content in sorted(generated_files.items(), key=lambda kv: str(kv[0])):
        rel_obj = _safe_plugin_relpath(str(raw_rel))
        if rel_obj is None:
            summary["errors"].append(f"{harness_id}: unsafe plugin relative path {raw_rel!r}")
            summary["harnesses"][harness_id] = {
                "status": "error",
                "config_path": str(config_path),
                "backup_path": None,
            }
            return False
        content_err = _validate_plugin_file_content(str(raw_rel), content, harness_id)
        if content_err is not None:
            summary["errors"].append(content_err)
            summary["harnesses"][harness_id] = {
                "status": "error",
                "config_path": str(config_path),
                "backup_path": None,
            }
            return False
        validated_map.append((str(raw_rel), plugin_dir / rel_obj, content))

    any_exist = False
    all_match = True
    for _rel, target, expected_content in validated_map:
        if target.exists() or target.is_symlink():
            any_exist = True
            if target.is_symlink() or not target.is_file():
                all_match = False
                continue
            try:
                cur_text = target.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n")
                if cur_text != expected_content.replace("\r\n", "\n"):
                    all_match = False
            except OSError:
                all_match = False
        else:
            all_match = False

    if any_exist and all_match:
        summary["verified"].append(harness_id)
        summary["harnesses"][harness_id] = {
            "status": "verified",
            "config_path": str(config_path),
            "backup_path": None,
        }
        return True

    outcome = "updated" if any_exist else "added"
    if dry_run:
        summary[outcome].append(harness_id)
        summary["actions"].append(
            f"[dry-run] would {'update' if any_exist else 'create'} {plugin_dir} "
            f"for {harness_id} ({len(validated_map)} files)"
        )
        summary["harnesses"][harness_id] = {
            "status": outcome,
            "config_path": str(config_path),
            "backup_path": None,
        }
        return True

    backup_path: Path | None = None
    if any_exist:
        backup_path, bak_warns = _backup_plugin_dir(plugin_dir, harness_id, home)
        summary["warnings"].extend(bak_warns)

    written_targets: list[Path] = []
    write_err: str | None = None
    for rel_str, target, content in validated_map:
        err = _atomic_write_text(target, content)
        if err is not None:
            write_err = err
            break
        written_targets.append(target)
        try:
            re_read = target.read_text(encoding="utf-8")
        except OSError as exc:
            write_err = f"post-write validation failed: cannot read {target}: {exc}"
            break
        val_err = _validate_plugin_file_content(rel_str, re_read, harness_id)
        if val_err is not None:
            write_err = f"post-write validation failed: {val_err}"
            break

    if write_err is not None:
        if backup_path is not None and backup_path.is_dir():
            for rel_str, target, _content in validated_map:
                rel_obj = _safe_plugin_relpath(rel_str)
                if rel_obj is None:
                    continue
                bak_file = backup_path / rel_obj
                if bak_file.is_file():
                    try:
                        shutil.copy2(bak_file, target)
                    except OSError:
                        pass
                elif target in written_targets:
                    try:
                        if target.exists():
                            target.unlink()
                    except OSError:
                        pass
        else:
            for target in written_targets:
                try:
                    if target.exists():
                        target.unlink()
                except OSError:
                    pass
        summary["errors"].append(f"{harness_id}: {write_err}")
        summary["harnesses"][harness_id] = {
            "status": "error",
            "config_path": str(config_path),
            "backup_path": str(backup_path) if backup_path else None,
        }
        return False

    summary[outcome].append(harness_id)
    summary["actions"].append(
        f"{'updated' if any_exist else 'created'} {plugin_dir} for {harness_id} ({len(validated_map)} files)"
    )
    reminder = _USER_ACTION_REMINDERS.get(harness_id)
    if reminder and reminder not in summary["user_actions"]:
        summary["user_actions"].append(reminder)
    summary["harnesses"][harness_id] = {
        "status": outcome,
        "config_path": str(config_path),
        "backup_path": str(backup_path) if backup_path else None,
    }
    return True


def _resolve_harness_config_path(
    harness_id: str,
    manifest: Mapping[str, Any],
    home: Path,
    env: Mapping[str, str],
    platform_name: str,
) -> Path:
    if harness_id == "antigravity":
        # Single global target (RFI 1d6c-19); honors AITOOLS_ANTIGRAVITY_CONFIG_DIR
        return _antigravity_config_dir(home, env) / "hooks.json"

    if harness_id == "opencode":
        # Auto-discovered V2 plugin package; honors OPENCODE_CONFIG_DIR
        return _opencode_config_dir(home, env) / "plugins" / "aitools" / "index.ts"

    if harness_id == "codex":
        codex_home = env.get("CODEX_HOME", "").strip()
        if codex_home:
            return Path(codex_home) / "hooks.json"

    harnesses = manifest.get("harnesses")
    if isinstance(harnesses, Mapping):
        spec = harnesses.get(harness_id)
        if isinstance(spec, Mapping):
            cfg_paths = spec.get("configPath")
            if isinstance(cfg_paths, Mapping):
                key = "windows" if platform_name.lower() == "windows" else "posix"
                raw = cfg_paths.get(key) or cfg_paths.get("posix")
                if isinstance(raw, str) and raw.strip():
                    return _expand_manifest_path(raw, home)

    if harness_id == "claude-code":
        return home / ".claude" / "settings.json"
    if harness_id == "cursor":
        return home / ".cursor" / "hooks.json"
    raise KeyError(f"No configPath defined in manifest for harness {harness_id!r}")


def _detect_target_harnesses(
    harnesses_arg: str,
    manifest: Mapping[str, Any],
    home: Path,
    env: Mapping[str, str],
    warnings: list[str],
    errors: list[str],
) -> list[str]:
    manifest_harnesses = manifest.get("harnesses")
    known_harnesses: set[str] = (
        set(manifest_harnesses.keys()) if isinstance(manifest_harnesses, Mapping) else set()
    )

    if harnesses_arg.strip().lower() == "auto":
        selected: list[str] = ["claude-code"]
        agy_dir = _antigravity_config_dir(home, env)
        if agy_dir.is_dir():
            selected.append("antigravity")
        elif shutil.which("agy", path=env.get("PATH")) is not None:
            warnings.append(
                f"antigravity: agy CLI found on PATH but {agy_dir} does not exist -- "
                "skipping (register-hooks.py never creates ~/.gemini/config)"
            )
        if (home / ".cursor").is_dir():
            selected.append("cursor")
        oc_dir = _opencode_config_dir(home, env)
        if oc_dir.is_dir():
            selected.append("opencode")
        elif shutil.which("opencode", path=env.get("PATH")) is not None:
            warnings.append(
                f"opencode: opencode CLI found on PATH but {oc_dir} does not exist -- "
                "skipping (register-hooks.py never creates ~/.config/opencode)"
            )
        return [h for h in selected if not known_harnesses or h in known_harnesses]

    selected_explicit: list[str] = []
    seen: set[str] = set()
    for raw_item in harnesses_arg.split(","):
        hid = raw_item.strip()
        if not hid or hid in seen:
            continue
        seen.add(hid)
        if known_harnesses and hid not in known_harnesses:
            errors.append(f"unknown harness in --harnesses: {hid}")
            continue
        selected_explicit.append(hid)
    if not selected_explicit and not errors:
        errors.append(f"empty --harnesses list: {harnesses_arg!r}")
    return selected_explicit


def _migrate_legacy_claude_hooks(
    home: Path,
    manifest: Mapping[str, Any],
    *,
    dry_run: bool,
    summary: dict[str, Any],
) -> None:
    """Back up and remove ONLY manifest retired/migrated files from ~/.claude/hooks/."""
    legacy_dir = home / ".claude" / "hooks"
    if not legacy_dir.is_dir():
        return

    removable: set[str] = set()
    for list_key in ("retired", "migrated_legacy"):
        items = manifest.get(list_key)
        if isinstance(items, list):
            for item in items:
                if isinstance(item, str) and item.strip():
                    removable.add(Path(item.strip()).name.lower())

    try:
        entries = sorted(legacy_dir.iterdir(), key=lambda p: p.name.lower())
    except OSError as exc:
        summary["warnings"].append(f"cannot list legacy hooks directory {legacy_dir}: {exc}")
        return

    for entry in entries:
        name = entry.name
        if name.startswith(".") or _BAK_ANY_RE.search(name) is not None:
            continue
        if entry.is_dir() and not entry.is_symlink():
            continue

        if name.lower() in removable:
            if dry_run:
                summary["removed"].append(name)
                summary["actions"].append(f"[dry-run] would back up and remove legacy hook {entry}")
                continue
            bak_path, bak_warns = _backup_file(entry)
            summary["warnings"].extend(bak_warns)
            if bak_path is None:
                summary["errors"].append(
                    f"legacy migration refused for {entry}: backup failed -- file kept"
                )
                continue
            try:
                entry.unlink()
            except OSError as exc:
                summary["errors"].append(f"failed to remove legacy hook {entry}: {exc}")
                continue
            summary["removed"].append(name)
            summary["actions"].append(f"backed up and removed legacy hook {entry} (backup: {bak_path})")
        else:
            summary["preserved"].append(name)


def _update_deployed_harnesses_marker(
    hooks_root: Path,
    registered_harnesses: list[str],
    *,
    explicit_mode: bool,
    dry_run: bool,
    summary: dict[str, Any],
) -> None:
    marker_path = hooks_root / _DEPLOYED_HARNESSES_FILENAME
    final_list: list[str] = []
    if explicit_mode and marker_path.is_file():
        try:
            prev = json.loads(marker_path.read_text(encoding="utf-8"))
            prev_list = prev.get("harnesses", []) if isinstance(prev, dict) else []
            if isinstance(prev_list, list):
                for item in prev_list:
                    if isinstance(item, str) and item.strip() and item not in final_list:
                        final_list.append(item)
        except (OSError, json.JSONDecodeError, ValueError):
            pass

    for hid in registered_harnesses:
        if hid not in final_list:
            final_list.append(hid)

    if dry_run:
        summary["actions"].append(
            f"[dry-run] would write {marker_path} with harnesses={final_list}"
        )
        return

    payload = {
        "harnesses": final_list,
        "updated": _utc_now(),
    }
    err = _atomic_write_json(marker_path, payload, ["harnesses", "updated"])
    if err is not None:
        summary["errors"].append(err)


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="register-hooks.py",
        description=(
            "Cross-platform manifest-driven hook registration engine for aitools "
            "(reads hooks-manifest.json v2.0, merges native harness configs safely)."
        ),
    )
    parser.add_argument(
        "--hooks-root",
        default=None,
        help="Deployed hooks directory holding hooks-manifest.json and dispatch.py (default: ~/.aitools/hooks).",
    )
    parser.add_argument(
        "--python",
        default=None,
        help="Absolute path to Python 3.10+ executable (rejects WindowsApps/System32/Sysnative shims).",
    )
    parser.add_argument(
        "--harnesses",
        default="auto",
        help="Target harnesses: 'auto' (detect Tier-1) or comma-separated IDs (e.g. claude-code,antigravity,cursor).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Report planned registrations and legacy removals without writing or deleting any files.",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Allow backing up and overwriting an existing harness config that contains corrupt JSON.",
    )
    parser.add_argument(
        "--summary-file",
        default=None,
        help="Optional path to also write the structured JSON summary.",
    )
    parser.add_argument(
        "--platform",
        default=None,
        choices=("posix", "macos", "linux", "windows"),
        help="Override target platform for command formatting (default: auto-detected).",
    )
    return parser


def _emit_summary(summary: Mapping[str, Any], summary_file: str | None) -> None:
    text = json.dumps(summary, indent=2, ensure_ascii=False) + "\n"
    sys.stdout.write(text)
    sys.stdout.flush()
    if summary_file:
        out_path = Path(summary_file)
        try:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(text, encoding="utf-8", newline="\n")
        except OSError as exc:
            sys.stderr.write(f"register-hooks: failed to write summary file {out_path}: {exc}\n")


def main(
    argv: list[str] | None = None,
    *,
    env: Mapping[str, str] | None = None,
) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    environ = env if env is not None else os.environ
    home = _resolve_home(environ)
    platform_name = args.platform or _default_platform()

    hooks_root = (
        Path(args.hooks_root).expanduser().resolve()
        if args.hooks_root
        else (home / ".aitools" / "hooks")
    )
    raw_python = args.python if args.python is not None else sys.executable

    summary: dict[str, Any] = {
        "dry_run": bool(args.dry_run),
        "python": raw_python,
        "hooks_root": str(hooks_root),
        "harnesses": {},
        "added": [],
        "updated": [],
        "verified": [],
        "removed": [],
        "preserved": [],
        "warnings": [],
        "errors": [],
        "actions": [],
        "user_actions": [],
    }

    # 1. Validate Python 3.10+ absolute non-shim path (Review Focus #2)
    validated_py, py_err = validate_python_executable(raw_python)
    if py_err is not None or validated_py is None:
        summary["errors"].append(py_err or "invalid python executable")
        _emit_summary(summary, args.summary_file)
        return 1
    summary["python"] = validated_py

    # 2. Validate hooks_root and load manifest v2.0
    manifest_path = hooks_root / _MANIFEST_FILENAME
    if not hooks_root.is_dir() or not manifest_path.is_file():
        summary["errors"].append(
            f"missing hooks manifest at {manifest_path} (deploy-harness must run before register-hooks)"
        )
        _emit_summary(summary, args.summary_file)
        return 1

    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, ValueError) as exc:
        summary["errors"].append(f"failed to parse manifest {manifest_path}: {exc}")
        _emit_summary(summary, args.summary_file)
        return 1

    if not isinstance(manifest, dict):
        summary["errors"].append(f"manifest {manifest_path} must be a JSON object")
        _emit_summary(summary, args.summary_file)
        return 1

    schema_ver = manifest.get("meta", {}).get("schemaVersion") if isinstance(manifest.get("meta"), Mapping) else None
    if schema_ver != "2.0":
        summary["errors"].append(
            f"unsupported manifest schemaVersion {schema_ver!r} in {manifest_path} (expected '2.0')"
        )
        _emit_summary(summary, args.summary_file)
        return 1

    # 3. Load ait_hooks.adapters from --hooks-root
    hooks_root_str = str(hooks_root)
    if hooks_root_str not in sys.path:
        sys.path.insert(0, hooks_root_str)
    try:
        from ait_hooks.adapters import get_adapter
    except Exception as exc:  # noqa: BLE001 -- report import error cleanly in summary
        summary["errors"].append(f"cannot import ait_hooks.adapters from {hooks_root}: {exc}")
        _emit_summary(summary, args.summary_file)
        return 1

    # 4. Determine target harnesses
    explicit_mode = args.harnesses.strip().lower() != "auto"
    target_harnesses = _detect_target_harnesses(
        args.harnesses,
        manifest,
        home,
        environ,
        summary["warnings"],
        summary["errors"],
    )

    managed_filenames = _collect_managed_filenames(manifest)
    registered_ok: list[str] = []

    # 5. Register each target harness via its adapter
    for harness_id in target_harnesses:
        try:
            config_path = _resolve_harness_config_path(
                harness_id, manifest, home, environ, platform_name
            )
        except KeyError as exc:
            summary["errors"].append(str(exc))
            summary["harnesses"][harness_id] = {"status": "error", "config_path": None, "backup_path": None}
            continue

        # RFI 1d6c-19 safety invariant: NEVER create ~/.gemini/config when absent
        if harness_id == "antigravity" and not config_path.parent.is_dir():
            summary["warnings"].append(
                f"antigravity: config directory {config_path.parent} does not exist -- "
                "skipping (never creates ~/.gemini/config)"
            )
            summary["harnesses"][harness_id] = {
                "status": "skipped",
                "config_path": str(config_path),
                "backup_path": None,
            }
            continue

        # Presence-guard invariant: NEVER create ~/.config/opencode (or ~/.opencode) when absent
        if harness_id == "opencode":
            oc_cfg_dir = _opencode_config_dir(home, environ)
            if not oc_cfg_dir.is_dir():
                summary["warnings"].append(
                    f"opencode: config directory {oc_cfg_dir} does not exist -- "
                    "skipping (never creates ~/.config/opencode)"
                )
                summary["harnesses"][harness_id] = {
                    "status": "skipped",
                    "config_path": str(config_path),
                    "backup_path": None,
                }
                continue

        try:
            adapter = get_adapter(harness_id)
        except KeyError:
            summary["errors"].append(f"no adapter registered in ait_hooks.adapters for {harness_id!r}")
            summary["harnesses"][harness_id] = {
                "status": "error",
                "config_path": str(config_path),
                "backup_path": None,
            }
            continue

        reg_mode = _resolve_registration_mode(harness_id, manifest, adapter)
        if reg_mode == "plugin-ts":
            ok = _register_plugin_ts(
                harness_id,
                adapter,
                manifest,
                hooks_root,
                validated_py,
                platform_name,
                config_path,
                home,
                dry_run=bool(args.dry_run),
                summary=summary,
            )
            if ok:
                registered_ok.append(harness_id)
            continue

        try:
            generated = adapter.generate_config(manifest, hooks_root, validated_py, platform_name)
        except Exception as exc:  # noqa: BLE001 -- surface adapter error cleanly
            summary["errors"].append(f"{harness_id}: adapter.generate_config failed: {exc}")
            summary["harnesses"][harness_id] = {
                "status": "error",
                "config_path": str(config_path),
                "backup_path": None,
            }
            continue

        # Read existing config (distinguish FileNotFoundError vs corrupt JSON)
        existing_data: dict[str, Any] = {}
        existed = False
        was_corrupt = False

        if config_path.exists() or config_path.is_symlink():
            existed = True
            try:
                raw_text = config_path.read_text(encoding="utf-8")
                parsed = json.loads(raw_text)
                if not isinstance(parsed, dict):
                    raise ValueError(f"expected JSON object, got {type(parsed).__name__}")
                existing_data = parsed
            except (OSError, json.JSONDecodeError, ValueError) as exc:
                was_corrupt = True
                if not args.force:
                    summary["errors"].append(
                        f"{harness_id}: {config_path} contains corrupt JSON ({exc}); "
                        "refusing overwrite without --force"
                    )
                    summary["harnesses"][harness_id] = {
                        "status": "error",
                        "config_path": str(config_path),
                        "backup_path": None,
                    }
                    continue
                summary["warnings"].append(
                    f"{harness_id}: {config_path} contains corrupt JSON ({exc}); "
                    "backing up and overwriting (--force)"
                )
                existing_data = {}

        merged, required_keys = _merge_config(harness_id, existing_data, generated, managed_filenames)

        # Idempotency check: skip write and backup when normalized JSON is identical
        if existed and not was_corrupt and existing_data == merged:
            summary["verified"].append(harness_id)
            summary["harnesses"][harness_id] = {
                "status": "verified",
                "config_path": str(config_path),
                "backup_path": None,
            }
            registered_ok.append(harness_id)
            continue

        outcome = "updated" if existed else "added"
        if args.dry_run:
            summary[outcome].append(harness_id)
            summary["actions"].append(
                f"[dry-run] would {'update' if existed else 'create'} {config_path} for {harness_id}"
            )
            summary["harnesses"][harness_id] = {
                "status": outcome,
                "config_path": str(config_path),
                "backup_path": None,
            }
            registered_ok.append(harness_id)
            continue

        backup_path: Path | None = None
        if existed:
            backup_path, bak_warns = _backup_file(config_path)
            summary["warnings"].extend(bak_warns)

        write_err = _atomic_write_json(
            config_path,
            merged,
            required_keys,
            backup_path=backup_path,
        )
        if write_err is not None:
            summary["errors"].append(f"{harness_id}: {write_err}")
            summary["harnesses"][harness_id] = {
                "status": "error",
                "config_path": str(config_path),
                "backup_path": str(backup_path) if backup_path else None,
            }
            continue

        summary[outcome].append(harness_id)
        summary["actions"].append(
            f"{'updated' if existed else 'created'} {config_path} for {harness_id}"
        )
        reminder = _USER_ACTION_REMINDERS.get(harness_id)
        if reminder and reminder not in summary["user_actions"]:
            summary["user_actions"].append(reminder)
        summary["harnesses"][harness_id] = {
            "status": outcome,
            "config_path": str(config_path),
            "backup_path": str(backup_path) if backup_path else None,
        }
        registered_ok.append(harness_id)

    # 6. Legacy ~/.claude/hooks/ migration (only when claude-code is targeted)
    if "claude-code" in target_harnesses:
        _migrate_legacy_claude_hooks(
            home,
            manifest,
            dry_run=bool(args.dry_run),
            summary=summary,
        )

    # 7. Write <hooks-root>/.deployed-harnesses.json
    if registered_ok:
        _update_deployed_harnesses_marker(
            hooks_root,
            registered_ok,
            explicit_mode=explicit_mode,
            dry_run=bool(args.dry_run),
            summary=summary,
        )

    _emit_summary(summary, args.summary_file)
    return 1 if summary["errors"] else 0


if __name__ == "__main__":
    sys.exit(main())
