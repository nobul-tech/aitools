#!/usr/bin/env python3
"""generate-harness-matrix.py -- generate and drift-check reference/harness-matrix.md.

Intent:
    Purpose: Deterministically generate reference/harness-matrix.md from
    shared/hooks/hooks-manifest.json, /tool-ops metadata, and harness adapter
    event maps, and verify zero drift in pre-push and 3-OS CI gates.
    Scope: Pure Python 3.10+ stdlib generator and freshness checker supporting
    --write, --check, --root, --output, --manifest, --tool-ops, and --quiet
    with atomic symlink-safe writes and 4-part drift diagnostics. NOT a hook
    dispatcher (shared/hooks/dispatch.py) or hook registrar
    (scripts/register-hooks.py).
    Audience: Maintainers adding harnesses or hooks, check-pre-push.{sh,ps1},
    3-OS CI workflows, and agents inspecting cross-harness hook support.

Usage:
    macOS / Linux (bash):
        python3 scripts/generate-harness-matrix.py --help
        python3 scripts/generate-harness-matrix.py --write
        python3 scripts/generate-harness-matrix.py --check
        python3 scripts/generate-harness-matrix.py --root . --check --quiet

    Windows (PowerShell):
        python scripts/generate-harness-matrix.py --help
        python scripts/generate-harness-matrix.py --write
        python scripts/generate-harness-matrix.py --check
        python scripts/generate-harness-matrix.py --root . --check --quiet

Exit status:
    0 = up to date (--check) or generated/unchanged (--write)
    1 = missing output or drift detected (--check)
    2 = usage, missing root, missing/corrupt input, or symlink/filesystem error

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import argparse
import ast
import difflib
import json
import os
import re
import stat
import sys
import tempfile
import textwrap
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

LINE_WIDTH = 80
MAX_DIFF_LINES = 60
EM_DASH = "\u2014"

DEFAULT_OUTPUT_REL = "reference/harness-matrix.md"
DEFAULT_MANIFEST_REL = "shared/hooks/hooks-manifest.json"
DEFAULT_TOOL_OPS_REL = "registries/tool-ops.json"

CANONICAL_EVENT_ORDER: tuple[str, ...] = (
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
)

HARNESS_TOOL_OPS_ALIASES: dict[str, str] = {
    "grok-tui": "grok-build",
}

# Names for harnesses whose /tool-ops entry, if any, is not joined by direct
# key or has no displayName. A direct-key /tool-ops displayName wins over this
# table (_derive_display_name), so do not add a harness that has one.
KNOWN_DISPLAY_NAMES: dict[str, str] = {
    "claude-code": "Claude Code",
    "cursor": "Cursor",
    "grok-tui": "Grok TUI (Grok Build)",
    "gemini-cli": "Gemini CLI",
}

# /tool-ops versionDeps.platforms keys that can be reported untested, in label
# order: (key, short label for the summary, long label for the note).
UNTESTED_PLATFORM_LABELS: tuple[tuple[str, str, str], ...] = (
    ("windows", "Win", "Windows"),
    ("linux", "Linux", "Linux"),
)

KNOWN_SURFACES: dict[str, tuple[str, ...]] = {
    "claude-code": ("cli", "desktop", "web"),
    "antigravity": ("app", "ide", "cli"),
    "cursor": ("ide", "cloud"),
    "grok-tui": ("cli (tui)",),
    "codex": ("cli",),
    "gemini-cli": ("cli",),
    "opencode": ("cli", "tui"),
}

GOVERNED_JSON_RE = re.compile(r"(?:^|[\\/])registries[\\/][A-Za-z0-9._-]+\.json$", re.IGNORECASE)
GOVERNED_JSON_INLINE_RE = re.compile(r"registries[\\/][A-Za-z0-9._-]+\.json", re.IGNORECASE)
HARNESS_ID_RE = re.compile(r"^[A-Za-z0-9_-]+$", re.ASCII)
BAD_PATH_CHARS = frozenset("<>{}*?$| \t\r\n")


@dataclass(frozen=True)
class EmpiricalStatus:
    summary: str
    note: str


@dataclass(frozen=True)
class HarnessRecord:
    harness_id: str
    display_name: str
    tier: str
    surfaces: str
    registration_mode: str
    config_posix: str
    config_windows: str
    timeout_unit: str
    supports_session_end: bool
    empirical: EmpiricalStatus
    ops_reference: str | None
    event_map: dict[str, str]
    has_adapter: bool


def _ensure_utf8_stream(stream: Any) -> None:
    """Ensure stdio streams emit UTF-8 with LF newlines (prevents Windows cp1252 errors)."""
    reconfig = getattr(stream, "reconfigure", None)
    if callable(reconfig):
        try:
            reconfig(encoding="utf-8", errors="replace", newline="\n")
        except (OSError, ValueError, AttributeError):
            pass


def _sanitize_governed_paths(text: str) -> str:
    """Replace any accidental raw registries/*.json paths with governed skill reference."""
    return GOVERNED_JSON_INLINE_RE.sub("`/tool-ops`", text)


def _escape_cell(text: str) -> str:
    """Escape pipe characters and normalize whitespace for a Markdown table cell."""
    cleaned = " ".join(text.replace("\r", " ").replace("\n", " ").split())
    return cleaned.replace("|", "\\|")


def _code_cell(text: str) -> str:
    """Format a non-empty string as a CommonMark-safe inline code span inside a Markdown table."""
    if not text:
        return EM_DASH
    escaped = _escape_cell(text)
    runs = re.findall(r"`+", escaped)
    fence = "`" * (max((len(r) for r in runs), default=0) + 1)
    if escaped.startswith("`") or escaped.endswith("`") or (
        len(fence) > 1 and (escaped.startswith(" ") or escaped.endswith(" "))
    ):
        return f"{fence} {escaped} {fence}"
    return f"{fence}{escaped}{fence}"


def _wrap_paragraph(text: str, width: int = LINE_WIDTH) -> str:
    """Wrap a prose paragraph cleanly without breaking inline tokens."""
    collapsed = " ".join(text.split())
    return textwrap.fill(
        collapsed,
        width=width,
        break_long_words=False,
        break_on_hyphens=False,
    )


def _wrap_bullet(text: str, width: int = LINE_WIDTH) -> str:
    """Wrap a Markdown unordered list item ('- ') with 2-space hanging indent."""
    collapsed = " ".join(text.split())
    return textwrap.fill(
        collapsed,
        width=width,
        initial_indent="- ",
        subsequent_indent="  ",
        break_long_words=False,
        break_on_hyphens=False,
    )


def _resolve_input_path(raw: str | None, default_rel: str, root: Path) -> Path:
    """Resolve an optional CLI path relative to root when not absolute."""
    if not raw:
        return root / default_rel
    candidate = Path(raw)
    return candidate if candidate.is_absolute() else (root / candidate)


def _display_rel(path: Path, root: Path) -> str:
    """Return a clean POSIX path relative to root when inside root, else basename/POSIX."""
    try:
        return path.resolve().relative_to(root.resolve()).as_posix()
    except (OSError, ValueError):
        return path.as_posix()


def _load_json_object(path: Path, label: str) -> dict[str, Any]:
    """Load a UTF-8 JSON file and validate that its root is a JSON object."""
    if not path.is_file():
        raise FileNotFoundError(f"{label} file not found: {path}")
    try:
        raw_text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise ValueError(f"cannot read {label} ({path}): {exc}") from exc
    try:
        data = json.loads(raw_text)
    except json.JSONDecodeError as exc:
        raise ValueError(f"corrupt JSON in {label} ({path}): {exc}") from exc
    if not isinstance(data, dict):
        raise ValueError(f"{label} root must be a JSON object: {path}")
    return data


def _validate_manifest(manifest: Mapping[str, Any]) -> None:
    """Validate required structural keys in hooks-manifest.json."""
    harnesses = manifest.get("harnesses")
    hooks = manifest.get("hooks")
    capabilities = manifest.get("capabilities")
    if not isinstance(harnesses, dict):
        raise ValueError("manifest must contain a 'harnesses' JSON object")
    if not isinstance(hooks, list):
        raise ValueError("manifest must contain a 'hooks' JSON array")
    if capabilities is not None and not isinstance(capabilities, dict):
        raise ValueError("manifest 'capabilities' must be a JSON object when present")


def _validate_tool_ops(tool_ops: Mapping[str, Any]) -> None:
    """Validate required structural keys in tool-ops metadata."""
    tools = tool_ops.get("tools")
    if not isinstance(tools, dict):
        raise ValueError("tool-ops metadata must contain a 'tools' JSON object")


def _load_adapter_event_map(root: Path, harness_id: str) -> tuple[bool, dict[str, str]]:
    """Read _CANONICAL_TO_NATIVE_EVENT from an adapter module via AST (no import side effects)."""
    if not HARNESS_ID_RE.fullmatch(harness_id):
        raise ValueError(f"invalid harness id slug: {harness_id!r}")
    slug = harness_id.replace("-", "_")
    adapter_path = root / "shared" / "hooks" / "ait_hooks" / "adapters" / f"{slug}.py"
    if not adapter_path.is_file():
        return False, {}
    try:
        source = adapter_path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise ValueError(f"cannot read adapter module ({adapter_path}): {exc}") from exc
    try:
        tree = ast.parse(source, filename=str(adapter_path))
    except SyntaxError as exc:
        raise ValueError(f"syntax error in adapter module ({adapter_path}): {exc}") from exc

    for node in tree.body:
        target_name = ""
        value_node: ast.AST | None = None
        if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
            target_name = node.target.id
            value_node = node.value
        elif isinstance(node, ast.Assign):
            for target in node.targets:
                if isinstance(target, ast.Name) and target.id == "_CANONICAL_TO_NATIVE_EVENT":
                    target_name = target.id
                    value_node = node.value
                    break
        if target_name == "_CANONICAL_TO_NATIVE_EVENT" and value_node is not None:
            try:
                raw_val = ast.literal_eval(value_node)
            except (ValueError, SyntaxError) as exc:
                raise ValueError(
                    f"non-literal _CANONICAL_TO_NATIVE_EVENT in adapter module ({adapter_path}): {exc}"
                ) from exc
            if not isinstance(raw_val, dict):
                raise ValueError(
                    f"_CANONICAL_TO_NATIVE_EVENT must be a dict literal in adapter module ({adapter_path})"
                )
            cleaned: dict[str, str] = {}
            for k, v in raw_val.items():
                if isinstance(k, str) and isinstance(v, str) and k and v:
                    cleaned[k] = v
            return True, cleaned
    return True, {}


def _resolve_tool_ops_entry(
    harness_id: str,
    tools: Mapping[str, Any],
) -> tuple[str | None, Mapping[str, Any] | None, bool]:
    """Join a manifest harness key to tool-ops tools via exact key, alias, formerKeys, or synonyms."""
    direct = tools.get(harness_id)
    if isinstance(direct, Mapping):
        return harness_id, direct, False

    alias_key = HARNESS_TOOL_OPS_ALIASES.get(harness_id)
    if alias_key is not None:
        aliased = tools.get(alias_key)
        if isinstance(aliased, Mapping):
            return alias_key, aliased, False

    for tool_key in sorted(tools.keys()):
        entry = tools[tool_key]
        if not isinstance(entry, Mapping):
            continue
        former = entry.get("formerKeys")
        if isinstance(former, list) and harness_id in former:
            is_cursor_ide = harness_id == "cursor" and isinstance(entry.get("cursorIde"), Mapping)
            return tool_key, entry, is_cursor_ide

    lowered = harness_id.lower()
    for tool_key in sorted(tools.keys()):
        entry = tools[tool_key]
        if not isinstance(entry, Mapping):
            continue
        synonyms = entry.get("synonyms")
        if isinstance(synonyms, list):
            if any(isinstance(s, str) and s.lower() == lowered for s in synonyms):
                return tool_key, entry, False

    return None, None, False


def _derive_display_name(
    harness_id: str,
    harness_cfg: Mapping[str, Any],
    tool_ops_entry: Mapping[str, Any] | None,
    is_cursor_ide: bool,
    joined_by_direct_key: bool = False,
) -> str:
    """Resolve human-readable display name for a harness.

    Order: manifest displayName, the Cursor IDE, the /tool-ops displayName when
    the entry is joined by direct key, KNOWN_DISPLAY_NAMES, the /tool-ops
    displayName of an entry joined by alias, formerKeys or synonyms, title case.
    """
    explicit = harness_cfg.get("displayName")
    if isinstance(explicit, str) and explicit.strip():
        return explicit.strip()
    if is_cursor_ide:
        return "Cursor"
    if joined_by_direct_key and tool_ops_entry is not None:
        direct_disp = tool_ops_entry.get("displayName")
        if isinstance(direct_disp, str) and direct_disp.strip():
            return direct_disp.strip()
    if harness_id in KNOWN_DISPLAY_NAMES:
        return KNOWN_DISPLAY_NAMES[harness_id]
    if tool_ops_entry is not None:
        disp = tool_ops_entry.get("displayName")
        if isinstance(disp, str) and disp.strip():
            return disp.strip()
    return " ".join(part.capitalize() for part in harness_id.replace("_", "-").split("-") if part)


def _derive_surfaces(harness_id: str, harness_cfg: Mapping[str, Any]) -> str:
    """Resolve supported surfaces for a harness from manifest or known product scope."""
    raw = harness_cfg.get("surfaces")
    if isinstance(raw, str) and raw.strip():
        return raw.strip()
    if isinstance(raw, list):
        items = [s.strip() for s in raw if isinstance(s, str) and s.strip()]
        if items:
            return ", ".join(items)
    known = KNOWN_SURFACES.get(harness_id)
    if known:
        return ", ".join(known)
    return "unspecified"


def _derive_registration_mode(harness_cfg: Mapping[str, Any]) -> str:
    """Resolve hook registration mode ('json-config', 'plugin-ts', etc.)."""
    explicit = harness_cfg.get("registrationMode")
    if isinstance(explicit, str) and explicit.strip():
        return explicit.strip()

    cfg = harness_cfg.get("configPath")
    sample = ""
    if isinstance(cfg, Mapping):
        raw_posix = cfg.get("posix")
        raw_win = cfg.get("windows")
        if isinstance(raw_posix, str) and raw_posix.strip():
            sample = raw_posix.strip()
        elif isinstance(raw_win, str) and raw_win.strip():
            sample = raw_win.strip()
    elif isinstance(cfg, str):
        sample = cfg.strip()

    lowered = sample.replace("\\", "/").lower()
    if lowered.endswith((".ts", ".mts", ".js", ".mjs")) or "/plugins/" in lowered:
        return "plugin-ts"
    if lowered.endswith((".json", ".jsonc")):
        return "json-config"
    if lowered.endswith(".toml"):
        return "toml-config"
    return "json-config"


def _extract_config_paths(harness_cfg: Mapping[str, Any]) -> tuple[str, str]:
    """Extract (posix, windows) config paths from manifest harness metadata."""
    cfg = harness_cfg.get("configPath")
    if isinstance(cfg, Mapping):
        p = cfg.get("posix")
        w = cfg.get("windows")
        return (
            p.strip() if isinstance(p, str) and p.strip() else "",
            w.strip() if isinstance(w, str) and w.strip() else "",
        )
    if isinstance(cfg, str) and cfg.strip():
        return cfg.strip(), ""
    return "", ""


def _resolve_ops_reference(
    root: Path,
    tool_key: str | None,
    tool_ops_entry: Mapping[str, Any] | None,
) -> str | None:
    """Return a verified existing repo-relative ops reference markdown path, or None."""
    candidates: list[str] = []
    if tool_ops_entry is not None:
        raw_ref = tool_ops_entry.get("reference")
        if isinstance(raw_ref, str) and raw_ref.strip():
            candidates.append(raw_ref.strip())
    if tool_key:
        candidates.append(f"reference/tool-ops-{tool_key}.md")

    resolved_root = root.resolve()
    for raw in candidates:
        norm = raw.replace("\\", "/")
        while norm.startswith("./"):
            norm = norm[2:]
        if not norm or any(ch in BAD_PATH_CHARS for ch in norm):
            continue
        if (
            norm.startswith(("/", "~"))
            or (len(norm) >= 2 and norm[1] == ":")
            or Path(norm).is_absolute()
            or ".." in Path(norm).parts
        ):
            continue
        if GOVERNED_JSON_RE.search(norm) or norm.lower().endswith(".json"):
            continue
        cand = root / norm
        try:
            resolved_cand = cand.resolve()
        except OSError:
            continue
        if not resolved_cand.is_relative_to(resolved_root):
            continue
        if cand.is_file():
            return norm
    return None


def _entry_matches_harness(entry: Mapping[str, Any], harness_id: str) -> bool:
    harnesses = entry.get("harnesses")
    if harnesses is None:
        return True
    if isinstance(harnesses, str):
        return harnesses == "*" or harnesses == harness_id
    if isinstance(harnesses, list):
        return "*" in harnesses or harness_id in harnesses
    return False


def _entry_events(entry: Mapping[str, Any]) -> list[str]:
    raw = entry.get("event")
    if raw is None:
        raw = entry.get("events")
    if isinstance(raw, str) and raw.strip():
        return [raw.strip()]
    if isinstance(raw, list):
        return [ev.strip() for ev in raw if isinstance(ev, str) and ev.strip()]
    return []


def _derive_event_map(
    harness_id: str,
    harness_cfg: Mapping[str, Any],
    manifest_hooks: list[Any],
    adapter_event_map: dict[str, str],
) -> dict[str, str]:
    """Combine adapter event map, optional manifest supportedEvents, and manifest hooks."""
    event_map: dict[str, str] = dict(adapter_event_map)

    raw_supported = harness_cfg.get("supportedEvents")
    if isinstance(raw_supported, Mapping):
        for canon, native in raw_supported.items():
            if isinstance(canon, str) and isinstance(native, str) and canon and native:
                event_map[canon] = native
    elif isinstance(raw_supported, list):
        for canon in raw_supported:
            if isinstance(canon, str) and canon and canon not in event_map:
                event_map[canon] = canon

    if not event_map:
        for entry in manifest_hooks:
            if not isinstance(entry, Mapping):
                continue
            if not _entry_matches_harness(entry, harness_id):
                continue
            for canon in _entry_events(entry):
                event_map.setdefault(canon, canon)

    if harness_cfg.get("supportsSessionEnd") is False:
        event_map.pop("session_end", None)

    return event_map


def _platform_coverage(
    version_deps: Any,
    verified_on_parts: list[str],
    verified_on_blob: str,
) -> tuple[bool, list[tuple[str, str]]]:
    """Return (macOS runtime verified, untested platforms as (short, long) labels).

    A structured /tool-ops `versionDeps.platforms` mapping is the only source
    when present: macOS counts as verified only when it is "tested", and
    Windows then Linux are listed only when "untested". Without the field,
    the `verifiedOn` prose heuristics decide.
    """
    platforms = version_deps.get("platforms") if isinstance(version_deps, Mapping) else None
    if isinstance(platforms, Mapping):
        macos_verified = platforms.get("macos") == "tested"
        untested = [
            (short, long_label)
            for key, short, long_label in UNTESTED_PLATFORM_LABELS
            if platforms.get(key) == "untested"
        ]
        return macos_verified, untested

    macos_verified = bool(verified_on_parts) and "macos" in verified_on_blob
    win_linux_untested = (
        "windows and linux untested" in verified_on_blob
        or "not verified on windows or linux" in verified_on_blob
    )
    untested = (
        [(short, long_label) for _, short, long_label in UNTESTED_PLATFORM_LABELS]
        if win_linux_untested
        else []
    )
    return macos_verified, untested


def _derive_empirical_status(
    harness_id: str,
    harness_cfg: Mapping[str, Any],
    tool_key: str | None,
    tool_ops_entry: Mapping[str, Any] | None,
    is_cursor_ide: bool,
    has_adapter: bool,
    supports_session_end: bool,
) -> EmpiricalStatus:
    """Derive honest T/D/U empirical verification status from manifest override or tool-ops data."""
    override = harness_cfg.get("empiricalStatus")
    if isinstance(override, str) and override.strip():
        summary = _sanitize_governed_paths(override.strip())
        extra = harness_cfg.get("empiricalNotes")
        if isinstance(extra, str) and extra.strip():
            note = f"Empirical status: {summary}. {_sanitize_governed_paths(extra.strip())}"
        else:
            note = f"Empirical status: {summary} (declared in manifest)."
        return EmpiricalStatus(summary=summary, note=note)

    if isinstance(override, Mapping):
        summary_raw = override.get("summary") or override.get("overall") or override.get("code")
        summary = _sanitize_governed_paths(str(summary_raw).strip()) if summary_raw else "U"
        extra = override.get("notes")
        if isinstance(extra, str) and extra.strip():
            note = f"Empirical status: {summary}. {_sanitize_governed_paths(extra.strip())}"
        else:
            note = f"Empirical status: {summary} (declared in manifest)."
        return EmpiricalStatus(summary=summary, note=note)

    adapter_phrase = "native adapter present" if has_adapter else "no adapter module yet"
    session_end_phrase = "" if supports_session_end else "; no SessionEnd event"

    if tool_ops_entry is None:
        if has_adapter:
            note = (
                f"Empirical status: U. No `/tool-ops` entry yet; "
                f"{adapter_phrase} (unit-tested only){session_end_phrase}."
            )
        else:
            note = (
                f"Empirical status: U. No `/tool-ops` entry yet; "
                f"{adapter_phrase}{session_end_phrase}."
            )
        return EmpiricalStatus(summary="U", note=note)

    if is_cursor_ide:
        note = (
            f"Empirical status: D. Matched via `/tool-ops` former key under "
            f"`{tool_key}` (preserved Cursor IDE records); {adapter_phrase} "
            f"(unit-tested), live hooks canary pending{session_end_phrase}."
        )
        return EmpiricalStatus(summary="D", note=note)

    verified_on_parts: list[str] = []
    version_deps = tool_ops_entry.get("versionDeps")
    if isinstance(version_deps, Mapping):
        vo = version_deps.get("verifiedOn")
        if isinstance(vo, str) and vo.strip():
            verified_on_parts.append(vo.strip())
    ctx_inj = tool_ops_entry.get("contextInjection")
    if isinstance(ctx_inj, Mapping):
        vo = ctx_inj.get("verifiedOn")
        if isinstance(vo, str) and vo.strip():
            verified_on_parts.append(vo.strip())
        hooks_contract = ctx_inj.get("hooksContract")
        if isinstance(hooks_contract, Mapping):
            vo = hooks_contract.get("verifiedOn")
            if isinstance(vo, str) and vo.strip():
                verified_on_parts.append(vo.strip())
    verified_on_blob = " ".join(verified_on_parts).lower()

    hooks_status_parts: list[str] = []
    raw_hs = tool_ops_entry.get("hooksStatus")
    if isinstance(raw_hs, str) and raw_hs.strip():
        hooks_status_parts.append(raw_hs.strip())
    verifications = tool_ops_entry.get("verifications")
    mock_probe_count = 0
    if isinstance(verifications, list):
        for item in verifications:
            if not isinstance(item, Mapping):
                continue
            if item.get("type") == "mock-json-pipe":
                mock_probe_count += 1
            tgt = item.get("target")
            if isinstance(tgt, str) and tgt.strip():
                hooks_status_parts.append(tgt.strip())
    hooks_status_blob = " ".join(hooks_status_parts).lower()

    has_runtime_verified, untested = _platform_coverage(
        version_deps, verified_on_parts, verified_on_blob
    )
    untested_short = ", ".join(short for short, _ in untested)
    untested_clause = " and ".join(long_label for _, long_label in untested) + " untested"
    hooks_pending = "pending" in hooks_status_blob or "pending" in verified_on_blob
    compat_tested_native_pending = (
        hooks_pending
        and "compat" in hooks_status_blob
        and "native" in hooks_status_blob
    )

    if compat_tested_native_pending:
        if untested:
            summary = (
                f"T (macOS compat) / D (native) / U ({untested_short})"
                if has_runtime_verified
                else f"T (compat) / D (native) / U ({untested_short})"
            )
            compat_clause = (
                "macOS Claude-compat hooks verified"
                if has_runtime_verified
                else "Claude-compat hooks verified"
            )
            clauses = [
                compat_clause,
                "native registration pending",
                untested_clause,
            ]
        else:
            summary = "T (compat) / D (native)"
            clauses = [
                "Claude-compat hooks verified",
                "native registration pending",
            ]
        note = (
            f"Empirical status: {summary}. Joined to `/tool-ops` key "
            f"`{tool_key}`; {', '.join(clauses)}; "
            f"{adapter_phrase}{session_end_phrase}."
        )
        return EmpiricalStatus(summary=summary, note=note)

    if hooks_pending:
        if has_runtime_verified and untested:
            summary = f"T (macOS runtime) / D (hooks) / U ({untested_short})"
            note = (
                f"Empirical status: {summary}. Joined to `/tool-ops` key "
                f"`{tool_key}`; macOS runtime probes verified, live real-home "
                f"hooks canary pending, {untested_clause}; "
                f"{adapter_phrase}{session_end_phrase}."
            )
        else:
            summary = "D"
            note = (
                f"Empirical status: D. Joined to `/tool-ops` key `{tool_key}`; "
                f"live hooks canary pending; {adapter_phrase}{session_end_phrase}."
            )
        return EmpiricalStatus(summary=summary, note=note)

    if tool_ops_entry.get("hooks") and mock_probe_count > 0:
        summary = f"T (macOS) / U ({untested_short})" if untested else "T"
        note = (
            f"Empirical status: {summary}. Joined to `/tool-ops` key "
            f"`{tool_key}` with {mock_probe_count} mock-pipe verification "
            f"target(s) and live hook coverage; {adapter_phrase}{session_end_phrase}."
        )
        return EmpiricalStatus(summary=summary, note=note)

    if tool_ops_entry.get("docAccess") or tool_ops_entry.get("contextInjection"):
        note = (
            f"Empirical status: D. Joined to `/tool-ops` key `{tool_key}` "
            f"(documented operational metadata); {adapter_phrase}{session_end_phrase}."
        )
        return EmpiricalStatus(summary="D", note=note)

    note = (
        f"Empirical status: U. Joined to `/tool-ops` key `{tool_key}` with no "
        f"verification record yet; {adapter_phrase}{session_end_phrase}."
    )
    return EmpiricalStatus(summary="U", note=note)


def _derive_hook_mode(entry: Mapping[str, Any], harness_id: str) -> str:
    """Resolve per-hook mode for a harness: enforce, observe, active, gated-off, or EM_DASH."""
    if not _entry_matches_harness(entry, harness_id):
        return EM_DASH

    if entry.get("enabled") is False:
        return "gated-off"

    config = entry.get("config")
    if isinstance(config, Mapping):
        if config.get("enabled") is False:
            return "gated-off"
        slug = harness_id.replace("-", "_")
        if config.get(f"{harness_id}_enabled") is False or config.get(f"{slug}_enabled") is False:
            return "gated-off"

    raw_mode = entry.get("mode")
    if isinstance(raw_mode, Mapping):
        val = raw_mode.get(harness_id, raw_mode.get("default"))
        if isinstance(val, str) and val.strip():
            return val.strip()
        return "active"
    if isinstance(raw_mode, str) and raw_mode.strip():
        return raw_mode.strip()

    return "active"


def _build_harness_records(
    root: Path,
    manifest: Mapping[str, Any],
    tool_ops: Mapping[str, Any],
) -> list[HarnessRecord]:
    """Build ordered HarnessRecord objects from manifest, tool-ops, and adapters."""
    harnesses_raw = manifest["harnesses"]
    hooks_raw = manifest["hooks"]
    tools_raw = tool_ops["tools"]

    records: list[HarnessRecord] = []
    for harness_id, raw_cfg in harnesses_raw.items():
        if not isinstance(harness_id, str) or not isinstance(raw_cfg, Mapping):
            continue
        has_adapter, adapter_events = _load_adapter_event_map(root, harness_id)
        tool_key, tool_ops_entry, is_cursor_ide = _resolve_tool_ops_entry(harness_id, tools_raw)
        # _resolve_tool_ops_entry returns the harness id itself as the key only
        # for a direct-key join (alias, formerKeys and synonyms return another key).
        display_name = _derive_display_name(
            harness_id,
            raw_cfg,
            tool_ops_entry,
            is_cursor_ide,
            joined_by_direct_key=tool_key == harness_id,
        )
        raw_tier = raw_cfg.get("tier")
        tier = f"Tier {raw_tier}" if isinstance(raw_tier, int) and not isinstance(raw_tier, bool) else EM_DASH
        surfaces = _derive_surfaces(harness_id, raw_cfg)
        reg_mode = _derive_registration_mode(raw_cfg)
        cfg_posix, cfg_win = _extract_config_paths(raw_cfg)
        raw_tu = raw_cfg.get("timeoutUnit")
        timeout_unit = raw_tu.strip() if isinstance(raw_tu, str) and raw_tu.strip() else "seconds"
        supports_session_end = raw_cfg.get("supportsSessionEnd") is not False
        ops_ref = _resolve_ops_reference(root, tool_key, tool_ops_entry)
        event_map = _derive_event_map(harness_id, raw_cfg, hooks_raw, adapter_events)
        empirical = _derive_empirical_status(
            harness_id=harness_id,
            harness_cfg=raw_cfg,
            tool_key=tool_key,
            tool_ops_entry=tool_ops_entry,
            is_cursor_ide=is_cursor_ide,
            has_adapter=has_adapter,
            supports_session_end=supports_session_end,
        )
        records.append(
            HarnessRecord(
                harness_id=harness_id,
                display_name=display_name,
                tier=tier,
                surfaces=surfaces,
                registration_mode=reg_mode,
                config_posix=cfg_posix,
                config_windows=cfg_win,
                timeout_unit=timeout_unit,
                supports_session_end=supports_session_end,
                empirical=empirical,
                ops_reference=ops_ref,
                event_map=event_map,
                has_adapter=has_adapter,
            )
        )
    return records


def _format_table(headers: list[str], rows: list[list[str]]) -> list[str]:
    """Render a GFM table with consistent spacing."""
    lines = [
        "| " + " | ".join(headers) + " |",
        "| " + " | ".join("---" for _ in headers) + " |",
    ]
    for row in rows:
        lines.append("| " + " | ".join(row) + " |")
    return lines


def _collect_canonical_events(records: list[HarnessRecord], manifest_hooks: list[Any]) -> list[str]:
    """Return canonical events in deterministic order (standard IR first, then sorted extras)."""
    extras: set[str] = set()
    standard = set(CANONICAL_EVENT_ORDER)
    for rec in records:
        for ev in rec.event_map:
            if ev not in standard:
                extras.add(ev)
    for entry in manifest_hooks:
        if not isinstance(entry, Mapping):
            continue
        for ev in _entry_events(entry):
            if ev not in standard:
                extras.add(ev)
    return list(CANONICAL_EVENT_ORDER) + sorted(extras)


def _collect_capabilities(manifest: Mapping[str, Any]) -> list[str]:
    """Return capabilities in deterministic manifest order plus any extra hook capabilities."""
    ordered: list[str] = []
    seen: set[str] = set()
    raw_caps = manifest.get("capabilities")
    if isinstance(raw_caps, Mapping):
        for cap in raw_caps:
            if isinstance(cap, str) and cap and cap not in seen:
                ordered.append(cap)
                seen.add(cap)
    extras: set[str] = set()
    for entry in manifest.get("hooks", []):
        if not isinstance(entry, Mapping):
            continue
        caps = entry.get("capabilities")
        if isinstance(caps, list):
            for cap in caps:
                if isinstance(cap, str) and cap and cap != "*" and cap not in seen:
                    extras.add(cap)
    return ordered + sorted(extras)


def _format_existing_path(root: Path, rel_path: str) -> str:
    """Backtick rel_path only if it exists under root; otherwise return plain text."""
    return f"`{rel_path}`" if (root / rel_path).exists() else rel_path


def render_matrix(
    root: Path,
    manifest: Mapping[str, Any],
    tool_ops: Mapping[str, Any],
) -> str:
    """Render the full deterministic UTF-8 LF reference/harness-matrix.md text."""
    records = _build_harness_records(root, manifest, tool_ops)
    manifest_hooks = manifest["hooks"]
    raw_caps = manifest.get("capabilities")
    manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}
    meta = manifest.get("meta")
    schema_ver = (
        str(meta["schemaVersion"]).strip()
        if isinstance(meta, Mapping) and meta.get("schemaVersion")
        else "2.0"
    )

    sections: list[str] = []

    # Title + explicit generated marker
    sections.append("# Harness Capability and Hook Matrix")
    sections.append(
        "<!-- GENERATED FILE: Managed by scripts/generate-harness-matrix.py.\n"
        "     Regenerate with: python3 scripts/generate-harness-matrix.py --write -->"
    )

    # Intent block (strict heading shape per shape.md)
    sections.append("## Intent")
    sections.append("### Purpose")
    sections.append(
        _wrap_paragraph(
            "Provide a single machine-generated matrix of every supported AI "
            "coding harness, its surfaces, hook registration mode, supported "
            "lifecycle events, tool capabilities, per-hook rollout modes, and "
            "empirical verification status."
        )
    )
    sections.append("### Scope")
    sections.append(
        _wrap_paragraph(
            "Harness overview, empirical status definitions and verification "
            "notes, lifecycle event mapping, tool capability matchers, "
            "per-hook rollout modes, and regeneration commands derived from "
            f"{_format_existing_path(root, DEFAULT_MANIFEST_REL)}, `/tool-ops` "
            "metadata, and harness adapter event maps. Excludes runtime hook "
            "engine internals, manual setup playbooks, and raw registry "
            "schemas (consult `/tool-ops` and `/tool-registry`)."
        )
    )
    sections.append("### Audience")
    sections.append(
        _wrap_paragraph(
            "Maintainers onboarding harnesses or hooks, pre-push and 3-OS CI "
            "freshness checks, and agents checking cross-harness hook support "
            "and verification status."
        )
    )

    # Generated artifact notice + dual bash & PowerShell commands
    sections.append("## Generated Artifact")
    sections.append(
        _wrap_paragraph(
            "This file is machine-generated by "
            f"{_format_existing_path(root, 'scripts/generate-harness-matrix.py')} "
            f"from {_format_existing_path(root, DEFAULT_MANIFEST_REL)} "
            f"(schema v{schema_ver}), `/tool-ops` metadata, and harness "
            "adapter event maps. Regenerate it after updating the hook "
            "manifest or `/tool-ops` metadata instead of editing by hand."
        )
    )
    sections.append("macOS / Linux (bash):")
    sections.append(
        "```bash\n"
        "python3 scripts/generate-harness-matrix.py --write\n"
        "python3 scripts/generate-harness-matrix.py --check\n"
        "```"
    )
    sections.append("Windows (PowerShell):")
    sections.append(
        "```powershell\n"
        "python scripts/generate-harness-matrix.py --write\n"
        "python scripts/generate-harness-matrix.py --check\n"
        "```"
    )

    # Empirical Status Key
    sections.append("## Empirical Status Key")
    sections.append(
        "\n".join(
            [
                _wrap_bullet(
                    "**T (Tested)**: Empirically verified on the stated "
                    "platform or hook execution path."
                ),
                _wrap_bullet(
                    "**D (Documented)**: Documented from official specs or "
                    "unit-tested in adapter suites, with live real-home canary "
                    "verification pending."
                ),
                _wrap_bullet(
                    "**U (Untested)**: No `/tool-ops` verification record "
                    "exists yet for this harness or platform."
                ),
            ]
        )
    )

    # Harness Overview table
    sections.append("## Harness Overview")
    overview_headers = [
        "Harness",
        "Display Name",
        "Tier",
        "Surfaces",
        "Registration Mode",
        "Config Path (POSIX / Windows)",
        "Timeout Unit",
        "SessionEnd",
        "Empirical Status",
        "Ops Reference",
    ]
    overview_rows: list[list[str]] = []
    for rec in records:
        if rec.config_posix and rec.config_windows:
            cfg_cell = f"{_code_cell(rec.config_posix)} / {_code_cell(rec.config_windows)}"
        elif rec.config_posix:
            cfg_cell = _code_cell(rec.config_posix)
        elif rec.config_windows:
            cfg_cell = _code_cell(rec.config_windows)
        else:
            cfg_cell = EM_DASH
        ops_cell = _code_cell(rec.ops_reference) if rec.ops_reference else EM_DASH
        overview_rows.append(
            [
                _code_cell(rec.harness_id),
                _escape_cell(rec.display_name),
                _escape_cell(rec.tier),
                _escape_cell(rec.surfaces),
                _code_cell(rec.registration_mode),
                cfg_cell,
                _code_cell(rec.timeout_unit),
                "yes" if rec.supports_session_end else "no",
                _escape_cell(rec.empirical.summary),
                ops_cell,
            ]
        )
    if overview_rows:
        sections.append("\n".join(_format_table(overview_headers, overview_rows)))
    else:
        sections.append(_wrap_paragraph("No harnesses declared in manifest."))

    # Supported Lifecycle Events table
    sections.append("## Supported Lifecycle Events")
    sections.append(
        _wrap_paragraph(
            "Native hook event names mapped from canonical IR events "
            f"(`{EM_DASH}` marks an unsupported event on that harness)."
        )
    )
    event_headers = ["Canonical Event"] + [_code_cell(rec.harness_id) for rec in records]
    event_rows: list[list[str]] = []
    for canon_ev in _collect_canonical_events(records, manifest_hooks):
        row = [_code_cell(canon_ev)]
        for rec in records:
            native = rec.event_map.get(canon_ev, "")
            row.append(_code_cell(native) if native else EM_DASH)
        event_rows.append(row)
    sections.append("\n".join(_format_table(event_headers, event_rows)))

    # Tool Capabilities table
    sections.append("## Tool Capabilities")
    sections.append(
        _wrap_paragraph(
            "Abstract hook capabilities mapped to native harness tool matchers "
            f"(`{EM_DASH}` marks no native matcher declared in the manifest)."
        )
    )
    cap_headers = ["Capability"] + [_code_cell(rec.harness_id) for rec in records]
    cap_rows: list[list[str]] = []
    for cap in _collect_capabilities(manifest):
        cap_entry = manifest_caps.get(cap)
        row = [_code_cell(cap)]
        for rec in records:
            matcher = ""
            if isinstance(cap_entry, Mapping):
                val = cap_entry.get(rec.harness_id)
                if isinstance(val, str):
                    matcher = val.strip()
            elif isinstance(cap_entry, str):
                matcher = cap_entry.strip()
            row.append(_code_cell(matcher) if matcher else EM_DASH)
        cap_rows.append(row)
    if cap_rows:
        sections.append("\n".join(_format_table(cap_headers, cap_rows)))
    else:
        sections.append(_wrap_paragraph("No tool capabilities declared in manifest."))

    # Hook Rollout Modes table
    sections.append("## Hook Rollout Modes")
    sections.append(
        _wrap_paragraph(
            "Per-hook execution mode across harnesses (`enforce`, `observe`, "
            f"`active`, `gated-off`, or `{EM_DASH}` when unregistered on that "
            "harness)."
        )
    )
    hook_headers = ["Hook ID", "Event(s)", "Group", "Capabilities"] + [
        _code_cell(rec.harness_id) for rec in records
    ]
    hook_rows: list[list[str]] = []
    for entry in manifest_hooks:
        if not isinstance(entry, Mapping):
            continue
        hook_id = str(entry.get("id", "")).strip()
        if not hook_id:
            continue
        events = _entry_events(entry)
        events_cell = ", ".join(_code_cell(ev) for ev in events) if events else EM_DASH
        group_raw = entry.get("group")
        group_cell = _code_cell(group_raw.strip()) if isinstance(group_raw, str) and group_raw.strip() else EM_DASH
        caps_raw = entry.get("capabilities")
        if isinstance(caps_raw, list):
            caps_items = [_code_cell(c.strip()) for c in caps_raw if isinstance(c, str) and c.strip()]
            caps_cell = ", ".join(caps_items) if caps_items else EM_DASH
        elif isinstance(caps_raw, str) and caps_raw.strip():
            caps_cell = _code_cell(caps_raw.strip())
        else:
            caps_cell = EM_DASH
        row = [_code_cell(hook_id), events_cell, group_cell, caps_cell]
        for rec in records:
            mode = _derive_hook_mode(entry, rec.harness_id)
            row.append(EM_DASH if mode == EM_DASH else _code_cell(mode))
        hook_rows.append(row)
    if hook_rows:
        sections.append("\n".join(_format_table(hook_headers, hook_rows)))
    else:
        sections.append(_wrap_paragraph("No hooks declared in manifest."))

    # Empirical Verification Notes
    sections.append("## Empirical Verification Notes")
    sections.append(
        _wrap_paragraph(
            "Per-harness provenance summary derived from `/tool-ops` metadata "
            "and manifest registration state."
        )
    )
    if records:
        notes_bullets = [
            _wrap_bullet(f"**`{rec.harness_id}`**: {rec.empirical.note}")
            for rec in records
        ]
        sections.append("\n".join(notes_bullets))
    else:
        sections.append(_wrap_paragraph("No harnesses declared in manifest."))

    # Cross-References (only backticking repo paths verified to exist on disk)
    sections.append("## Cross-References")
    xref_items: list[str] = [
        _wrap_bullet(
            f"Hook manifest source of truth: "
            f"{_format_existing_path(root, DEFAULT_MANIFEST_REL)}"
        ),
        _wrap_bullet(
            f"Matrix generator script: "
            f"{_format_existing_path(root, 'scripts/generate-harness-matrix.py')}"
        ),
        _wrap_bullet(
            "Structured per-harness operational metadata: `/tool-ops` skill"
        ),
    ]
    for doc_rel, label in (
        (".claude/rules/hook-lifecycle.md", "Hook lifecycle and deployment rules"),
        (".claude/rules/hook-rollout.md", "Hook rollout and observe-to-enforce checklist"),
        ("reference/hook-spec-template.md", "Hook authoring spec template and wire contracts"),
    ):
        if (root / doc_rel).is_file():
            xref_items.append(_wrap_bullet(f"{label}: `{doc_rel}`"))

    seen_ops_refs: set[str] = set()
    ops_refs_ordered: list[str] = []
    for rec in records:
        if rec.ops_reference and rec.ops_reference not in seen_ops_refs:
            seen_ops_refs.add(rec.ops_reference)
            ops_refs_ordered.append(rec.ops_reference)
    if ops_refs_ordered:
        formatted_refs = ", ".join(f"`{p}`" for p in ops_refs_ordered)
        xref_items.append(_wrap_bullet(f"Per-harness operational references: {formatted_refs}"))

    sections.append("\n".join(xref_items))

    rendered = "\n\n".join(sections) + "\n"
    if GOVERNED_JSON_INLINE_RE.search(rendered):
        raise ValueError("rendered matrix leaked a raw governed registry JSON path")
    return rendered


def _check_output_symlinks(output_path: Path, root: Path | None = None) -> None:
    """Refuse symlink leaf or intermediate symlink components strictly inside root."""
    if output_path.is_symlink():
        raise ValueError(f"refusing symlink output path: {output_path}")
    if root is None:
        return
    base_candidates: list[Path] = [root, Path(os.path.abspath(root))]
    try:
        base_candidates.append(root.resolve())
    except OSError:
        pass
    rel_parts: tuple[str, ...] | None = None
    walk_base: Path | None = None
    for candidate_base in base_candidates:
        try:
            rel = output_path.relative_to(candidate_base)
            rel_parts = rel.parts
            walk_base = candidate_base
            break
        except ValueError:
            continue
    if rel_parts is None or walk_base is None:
        return
    current = walk_base
    for part in rel_parts[:-1]:
        current = current / part
        if current.is_symlink():
            raise ValueError(
                f"refusing intermediate symlink component in output path: {current}"
            )


def _write_atomic(output_path: Path, payload: bytes, *, root: Path | None = None) -> bool:
    """Atomically write payload to output_path if changed. Returns True if written."""
    _check_output_symlinks(output_path, root=root)
    if output_path.exists() and output_path.is_dir():
        raise ValueError(f"output path is a directory: {output_path}")

    target_mode = 0o644
    existing_mode: int | None = None
    if output_path.is_file():
        if os.name != "nt":
            existing_mode = stat.S_IMODE(output_path.stat().st_mode)
            if (existing_mode & 0o044) != 0:
                target_mode = existing_mode
        existing = output_path.read_bytes()
        if existing == payload and (existing_mode is None or (existing_mode & 0o044) != 0):
            return False

    output_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="wb",
            dir=output_path.parent,
            prefix=f".{output_path.name}.",
            suffix=".tmp",
            delete=False,
        ) as handle:
            tmp_path = Path(handle.name)
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        if os.name != "nt":
            os.chmod(tmp_path, target_mode)
        os.replace(tmp_path, output_path)
        tmp_path = None
        return True
    finally:
        if tmp_path is not None and tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass


def _print_four_part_diagnostic(
    defect: str,
    *,
    diff_lines: list[str] | None = None,
    quiet: bool = False,
) -> None:
    """Emit the 4-part actionable drift diagnostic plus optional concise unified diff."""
    print(f"defect: {defect}")
    print(
        "owner: scripts/generate-harness-matrix.py "
        "(inputs: shared/hooks/hooks-manifest.json, /tool-ops metadata)"
    )
    print("repair:")
    print("  macOS / Linux (bash): python3 scripts/generate-harness-matrix.py --write")
    print("  Windows (PowerShell): python scripts/generate-harness-matrix.py --write")
    print("retest:")
    print("  macOS / Linux (bash): python3 scripts/generate-harness-matrix.py --check")
    print("  Windows (PowerShell): python scripts/generate-harness-matrix.py --check")
    if not quiet and diff_lines:
        print("")
        if len(diff_lines) > MAX_DIFF_LINES:
            for line in diff_lines[:MAX_DIFF_LINES]:
                print(line)
            omitted = len(diff_lines) - MAX_DIFF_LINES
            print(f"... ({omitted} more diff line(s) omitted)")
        else:
            for line in diff_lines:
                print(line)


def _check_output(
    output_path: Path,
    display_out: str,
    expected_bytes: bytes,
    *,
    quiet: bool,
    root: Path | None = None,
) -> int:
    """Verify output_path matches expected_bytes byte-for-byte."""
    try:
        _check_output_symlinks(output_path, root=root)
    except ValueError as exc:
        print(f"generate-harness-matrix: {exc}", file=sys.stderr)
        return 2
    if output_path.exists() and output_path.is_dir():
        print(
            f"generate-harness-matrix: output path is a directory: {output_path}",
            file=sys.stderr,
        )
        return 2
    if not output_path.exists():
        _print_four_part_diagnostic(
            f"{display_out} is missing (generated harness matrix not found)",
            quiet=quiet,
        )
        return 1

    try:
        actual_bytes = output_path.read_bytes()
    except OSError as exc:
        print(
            f"generate-harness-matrix: cannot read {output_path}: {exc}",
            file=sys.stderr,
        )
        return 2

    if actual_bytes == expected_bytes:
        if not quiet:
            print(f"generate-harness-matrix: up to date: {display_out}")
        return 0

    actual_text = actual_bytes.decode("utf-8", errors="replace").replace("\r\n", "\n")
    expected_text = expected_bytes.decode("utf-8")
    diff_lines = list(
        difflib.unified_diff(
            actual_text.splitlines(),
            expected_text.splitlines(),
            fromfile=f"a/{display_out}",
            tofile=f"b/{display_out}",
            n=2,
            lineterm="",
        )
    )
    if not diff_lines:
        diff_lines = [
            "diff: byte-level mismatch (UTF-8 BOM, CRLF/LF line endings, or trailing newline differs)"
        ]
    _print_four_part_diagnostic(
        f"{display_out} is out of date with generator inputs (drift detected)",
        diff_lines=diff_lines,
        quiet=quiet,
    )
    return 1


def build_parser() -> argparse.ArgumentParser:
    """Build CLI argument parser with dual bash and PowerShell examples."""
    epilog = (
        "Examples:\n"
        "  macOS / Linux (bash):\n"
        "    python3 scripts/generate-harness-matrix.py --write\n"
        "    python3 scripts/generate-harness-matrix.py --check\n"
        "    python3 scripts/generate-harness-matrix.py --root . --check --quiet\n"
        "\n"
        "  Windows (PowerShell):\n"
        "    python scripts/generate-harness-matrix.py --write\n"
        "    python scripts/generate-harness-matrix.py --check\n"
        "    python scripts/generate-harness-matrix.py --root . --check --quiet\n"
    )
    ap = argparse.ArgumentParser(
        prog="generate-harness-matrix.py",
        description=(
            "Generate and drift-check reference/harness-matrix.md from "
            "shared/hooks/hooks-manifest.json, /tool-ops metadata, and "
            "harness adapters."
        ),
        epilog=epilog,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--write",
        action="store_true",
        help="Generate and atomically write the harness matrix if changed.",
    )
    mode.add_argument(
        "--check",
        action="store_true",
        help="Verify the harness matrix matches generator output byte-for-byte.",
    )
    ap.add_argument(
        "--root",
        metavar="DIR",
        default=None,
        help="Repository root directory (default: parent of this script's directory).",
    )
    ap.add_argument(
        "--output",
        metavar="PATH",
        default=None,
        help=f"Output Markdown path (default: {DEFAULT_OUTPUT_REL} under --root).",
    )
    ap.add_argument(
        "--manifest",
        metavar="PATH",
        default=None,
        help=f"Path to hooks-manifest.json (default: {DEFAULT_MANIFEST_REL} under --root).",
    )
    ap.add_argument(
        "--tool-ops",
        metavar="PATH",
        default=None,
        help="Path to /tool-ops registry JSON (default: registries/tool-ops.json under --root).",
    )
    ap.add_argument(
        "--quiet",
        action="store_true",
        help="Suppress routine success output and unified diff hunks on drift.",
    )
    return ap


def main(argv: list[str] | None = None) -> int:
    _ensure_utf8_stream(sys.stdout)
    _ensure_utf8_stream(sys.stderr)
    parser = build_parser()
    args = parser.parse_args(argv)

    root = Path(args.root) if args.root else Path(__file__).resolve().parent.parent
    if not root.is_dir():
        print(f"generate-harness-matrix: root directory not found: {root}", file=sys.stderr)
        return 2

    manifest_path = _resolve_input_path(args.manifest, DEFAULT_MANIFEST_REL, root)
    tool_ops_path = _resolve_input_path(args.tool_ops, DEFAULT_TOOL_OPS_REL, root)
    output_path = _resolve_input_path(args.output, DEFAULT_OUTPUT_REL, root)
    display_out = _display_rel(output_path, root)

    try:
        manifest = _load_json_object(manifest_path, "hooks manifest")
        _validate_manifest(manifest)
        tool_ops = _load_json_object(tool_ops_path, "tool-ops metadata")
        _validate_tool_ops(tool_ops)
        rendered = render_matrix(root, manifest, tool_ops)
    except (FileNotFoundError, ValueError, OSError) as exc:
        print(f"generate-harness-matrix: {exc}", file=sys.stderr)
        return 2

    if not rendered.strip():
        print("generate-harness-matrix: rendered output is empty", file=sys.stderr)
        return 2
    expected_bytes = rendered.encode("utf-8")

    if args.check:
        return _check_output(output_path, display_out, expected_bytes, quiet=args.quiet, root=root)

    try:
        changed = _write_atomic(output_path, expected_bytes, root=root)
    except (ValueError, OSError) as exc:
        print(f"generate-harness-matrix: {exc}", file=sys.stderr)
        return 2

    if not args.quiet:
        verb = "wrote" if changed else "up to date"
        print(f"generate-harness-matrix: {verb}: {display_out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
