"""ait_hooks.hooks.subagent_skills_list -- child-scoped dynamic skills-list injector.

Intent:
    Purpose: Give every subagent the runtime list of available skills (name,
    description, SKILL.md directory) across project, Claude, shared
    `~/.agents/skills/`, aitools harness, Cursor, Grok, and Antigravity
    `~/.gemini/` roots (including 3-state enabled Antigravity plugins and
    builtins), firing EXCLUSIVELY on child-scoped events (NEVER parent-scoped
    `pre_tool_use(subagent)`): Claude Code and Codex CLI `subagent_start`,
    Grok Build first child `post_tool_use` (once-only `O_EXCL` marker + 7-day
    non-symlink pruning + `B-2` symlink/0700 safety via `ait_hooks.state`), and
    canary-gated Antigravity `session_start`/`pre_model` (`invocation_num == 0`).
    Preserves UTF-8 paths and descriptions without mojibake (`B-4`), honors the
    retired skills manifest in user/harness dirs only (never project dirs),
    enforces the `<= 9,000`-char `160..60, 0` description ladder + lowest-
    precedence drop, emits `hook_fire` telemetry (`src: "ssl"`), and always
    allows (exit 0).
    Scope: Child-event gating, once-only Grok child state marker management,
    root discovery (including `~/.agents/skills/` and `~/.gemini/`), YAML
    frontmatter parsing, budget formatting, fallback messaging, and telemetry.
    NOT harness wire adapters (`adapters/`) or manifest registration
    (`register-hooks.py`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and lifecycle tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import os
import re
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict
from ait_hooks.runtime import RuntimeContext, find_git_root
from ait_hooks.state import (
    claim_exclusive_marker,
    ensure_state_dir,
    prune_old_files,
    sanitize_token,
    state_dir_path,
    state_is_safe,
)

HOOK_ID = "subagent-skills-list"
STATE_SUBDIR = "skills-list"
PRUNE_MAX_AGE_DAYS = 7
BUDGET_CHARS = 9000
MAX_SCAN_DEPTH = 3
_DESC_CAPS: tuple[int, ...] = (160, 150, 140, 130, 120, 110, 100, 90, 80, 70, 60, 0)

_FM_DELIMITER_RE = re.compile(r"^---\s*$")
_FM_KEY_RE = re.compile(r"^(name|description)\s*:(.*)$")
_FM_CONT_RE = re.compile(r"^(?:\s|$)")
_YAML_BLOCK_SCALAR_RE = re.compile(r"^[>|][+-]?[0-9]?\s*(?:#.*)?$")
_YAML_DQ_RE = re.compile(r'^"((?:[^"\\]|\\.)*)"', re.DOTALL)
_YAML_SQ_RE = re.compile(r"^'((?:[^']|'')*)'", re.DOTALL)
_YAML_DQ_ESC_RE = re.compile(r"\\(.)")
_WS_COLLAPSE_RE = re.compile(r"\s+")


@dataclass(frozen=True)
class _SkillRoot:
    label: str
    check_retired: bool
    path: Path
    disp: str


@dataclass(frozen=True)
class _SkillEntry:
    root_idx: int
    cont: str
    leaf: str
    name: str
    desc: str


def _effective_env(config: Mapping[str, Any]) -> Mapping[str, str]:
    raw_env = config.get("env")
    if isinstance(raw_env, Mapping):
        return {str(k): str(v) for k, v in raw_env.items()}
    return os.environ


def _tmp_root_from_config(config: Mapping[str, Any], env: Mapping[str, str]) -> Path | None:
    raw_tmp = config.get("tmp_root")
    if isinstance(raw_tmp, Path):
        return raw_tmp
    if isinstance(raw_tmp, str) and raw_tmp.strip():
        return Path(raw_tmp)
    env_tmp = env.get("TMPDIR", "").strip()
    if env_tmp:
        return Path(env_tmp)
    return None


def _display_path(path: Path) -> str:
    """Return a clean forward-slash path string without trailing slash (except '/')."""
    text = str(path).replace("\\", "/")
    if text != "/" and text.endswith("/"):
        text = text.rstrip("/")
    return text


def _safe_resolve(path: Path) -> Path:
    try:
        return path.resolve()
    except OSError:
        return path


def _skip_dir_name(name: str) -> bool:
    return not name or name.startswith(".") or ".bak." in name


def _read_json_object(path: Path) -> dict[str, Any] | None:
    try:
        raw = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    cleaned = raw.lstrip("\ufeff")
    try:
        parsed = json.loads(cleaned)
    except (json.JSONDecodeError, ValueError):
        return None
    return parsed if isinstance(parsed, dict) else None


def _is_antigravity_plugin_enabled(
    plugin_dir: Path,
    config_plugins: Mapping[str, Any],
) -> bool:
    """3-state Antigravity plugin enablement matching aitools-lib.sh antigravity_enabled_plugin_info.

    1. config.json.plugins[<dir>].enabled === False -> disabled
    2. config.json.plugins[<dir>].enabled === True  -> enabled
    3. omitted -> enabled unless <dir>/plugin.json or <dir>/.antigravity-plugin/plugin.json
       sets disabled === True
    """
    cfg_entry = config_plugins.get(plugin_dir.name)
    if isinstance(cfg_entry, Mapping) and isinstance(cfg_entry.get("enabled"), bool):
        return bool(cfg_entry["enabled"])

    manifest_path = plugin_dir / "plugin.json"
    if not manifest_path.is_file():
        manifest_path = plugin_dir / ".antigravity-plugin" / "plugin.json"
    manifest = _read_json_object(manifest_path)
    if manifest is not None and manifest.get("disabled") is True:
        return False
    return True


def _resolve_home(ctx: RuntimeContext, config: Mapping[str, Any]) -> Path | None:
    if "home" in config:
        raw_home = config["home"]
        if raw_home is None:
            return None
        if isinstance(raw_home, Path):
            return raw_home
        if isinstance(raw_home, str):
            stripped = raw_home.strip()
            return Path(stripped) if stripped else None
    return ctx.home


def _resolve_project_root(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    env: Mapping[str, str],
) -> Path | None:
    claude_proj = env.get("CLAUDE_PROJECT_DIR", "").strip()
    if claude_proj:
        p = Path(claude_proj)
        try:
            if p.is_dir():
                return p
        except OSError:
            pass

    if event.cwd:
        git_top = find_git_root(event.cwd)
        if git_top is not None:
            return git_top
        cwd_path = Path(event.cwd)
        try:
            if cwd_path.is_dir():
                return cwd_path
        except OSError:
            pass

    if ctx.project_root is not None:
        try:
            if ctx.project_root.is_dir():
                return ctx.project_root
        except OSError:
            pass

    return None


def _discover_roots(
    home: Path | None,
    project_root: Path | None,
    env: Mapping[str, str],
) -> list[_SkillRoot]:
    """Return existing skill roots in strict precedence order, deduplicated by path."""
    roots: list[_SkillRoot] = []
    seen_paths: set[str] = set()

    def _add(label: str, check_retired: bool, candidate: Path) -> None:
        try:
            if not candidate.is_dir():
                return
        except OSError:
            return
        disp = _display_path(candidate)
        key = str(_safe_resolve(candidate))
        if disp in seen_paths or key in seen_paths:
            return
        seen_paths.add(disp)
        seen_paths.add(key)
        roots.append(_SkillRoot(label=label, check_retired=check_retired, path=candidate, disp=disp))

    # 1. Project roots (skipped when PROJECT == HOME so retired manifest stays enforced)
    same_as_home = (
        project_root is not None
        and home is not None
        and _safe_resolve(project_root) == _safe_resolve(home)
    )
    if project_root is not None and not same_as_home:
        _add("project", False, project_root / ".claude" / "skills")
        _add("project", False, project_root / ".grok" / "skills")
        _add("project", False, project_root / ".cursor" / "skills")
        _add("project", False, project_root / ".agents" / "skills")

    # 2. Claude user, shared agents user (~/.agents/skills), aitools harness, Cursor user
    if home is not None:
        _add("claude user", True, home / ".claude" / "skills")
        _add("agents user", True, home / ".agents" / "skills")
        _add("aitools harness", True, home / ".aitools" / "skills")
        _add("cursor user", True, home / ".cursor" / "skills")

    # 3. Grok user & bundled
    grok_raw = env.get("GROK_HOME", "").strip()
    grok_home: Path | None = None
    if grok_raw:
        grok_home = Path(grok_raw)
    elif home is not None:
        grok_home = home / ".grok"
    if grok_home is not None:
        _add("grok user", False, grok_home / "skills")
        _add("grok bundled", False, grok_home / "bundled" / "skills")

    # 4. Antigravity ~/.gemini/ roots (user skills, 3-state enabled plugins, builtin)
    if home is not None:
        gemini_cfg_dir = home / ".gemini" / "config"
        _add("antigravity user", True, gemini_cfg_dir / "skills")

        plugins_root = gemini_cfg_dir / "plugins"
        try:
            has_plugins_dir = plugins_root.is_dir()
        except OSError:
            has_plugins_dir = False
        if has_plugins_dir:
            cfg_json = _read_json_object(gemini_cfg_dir / "config.json") or {}
            raw_plugins = cfg_json.get("plugins")
            config_plugins: Mapping[str, Any] = (
                raw_plugins if isinstance(raw_plugins, Mapping) else {}
            )
            try:
                plugin_entries = sorted(
                    plugins_root.iterdir(),
                    key=lambda p: (p.name.lower(), p.name),
                )
            except OSError:
                plugin_entries = []
            for p_dir in plugin_entries:
                if _skip_dir_name(p_dir.name):
                    continue
                try:
                    if not p_dir.is_dir():
                        continue
                except OSError:
                    continue
                if _is_antigravity_plugin_enabled(p_dir, config_plugins):
                    _add(f"antigravity plugin {p_dir.name}", False, p_dir / "skills")

        _add("antigravity builtin", False, home / ".gemini" / "antigravity" / "builtin" / "skills")

    return roots


def _load_retired_skills(home: Path | None) -> set[str]:
    """Load skill names marked `retired` from `~/.aitools/skills/.aitools-skills-manifest`."""
    retired: set[str] = set()
    if home is None:
        return retired
    manifest_path = home / ".aitools" / "skills" / ".aitools-skills-manifest"
    try:
        raw = manifest_path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return retired
    for line in raw.splitlines():
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) >= 2 and parts[1].strip() == "retired" and parts[0]:
            retired.add(parts[0])
    return retired


def _list_subdirs(directory: Path) -> list[str]:
    try:
        names = [
            entry.name
            for entry in directory.iterdir()
            if not _skip_dir_name(entry.name) and entry.is_dir()
        ]
    except OSError:
        return []
    return sorted(names, key=lambda n: (n.lower(), n))


def _find_skills(root: Path, rel: str, depth: int, out: list[str]) -> None:
    """Recursively find relative skill directories holding SKILL.md up to MAX_SCAN_DEPTH."""
    current = root if not rel else root / rel
    for name in _list_subdirs(current):
        rel_path = name if not rel else f"{rel}/{name}"
        skill_md = root / rel_path / "SKILL.md"
        try:
            is_skill = skill_md.is_file()
        except OSError:
            is_skill = False
        if is_skill:
            out.append(rel_path)
        elif depth < MAX_SCAN_DEPTH:
            _find_skills(root, rel_path, depth + 1, out)


def _parse_yaml_scalar(first_val: str, cont_lines: list[str]) -> str:
    """Parse a single YAML frontmatter scalar (plain, quoted, folded, or literal)."""
    trimmed_cont = [line.strip() for line in cont_lines]
    if _YAML_BLOCK_SCALAR_RE.match(first_val):
        val = " ".join(c for c in trimmed_cont if c)
    elif first_val.startswith('"'):
        joined = " ".join([first_val, *trimmed_cont])
        m = _YAML_DQ_RE.match(joined)
        val = m.group(1) if m else joined[1:]
        val = _YAML_DQ_ESC_RE.sub(lambda mm: " " if mm.group(1) in ("n", "t") else mm.group(1), val)
    elif first_val.startswith("'"):
        joined = " ".join([first_val, *trimmed_cont])
        m = _YAML_SQ_RE.match(joined)
        val = m.group(1) if m else joined[1:]
        val = val.replace("''", "'")
    else:
        val = " ".join(part for part in [first_val, *trimmed_cont] if part)
    return _WS_COLLAPSE_RE.sub(" ", val).strip()


def _parse_frontmatter(skill_md: Path) -> tuple[str, str]:
    """Extract `(name, description)` from SKILL.md YAML frontmatter (up to 200 lines)."""
    fm_lines: list[str] = []
    started = False
    try:
        with skill_md.open("r", encoding="utf-8", errors="replace") as handle:
            for idx, raw_line in enumerate(handle, start=1):
                if idx > 200:
                    break
                line = raw_line.rstrip("\r\n")
                if not started:
                    line = line.lstrip("\ufeff")
                    if not _FM_DELIMITER_RE.match(line):
                        break
                    started = True
                    continue
                if _FM_DELIMITER_RE.match(line):
                    break
                fm_lines.append(line)
    except OSError:
        return "", ""

    values: dict[str, str] = {}
    i = 0
    total_lines = len(fm_lines)
    while i < total_lines:
        match = _FM_KEY_RE.match(fm_lines[i])
        if match is None:
            i += 1
            continue
        key = match.group(1)
        first_val = match.group(2).strip()
        cont: list[str] = []
        j = i + 1
        while j < total_lines and _FM_CONT_RE.match(fm_lines[j]):
            cont.append(fm_lines[j])
            j += 1
        if key not in values:
            values[key] = _parse_yaml_scalar(first_val, cont)
        i = j

    return values.get("name", ""), values.get("description", "")


def _collect_skills(
    roots: list[_SkillRoot],
    retired: set[str],
) -> tuple[list[_SkillEntry], int]:
    """Scan all roots in precedence order, returning `(deduped_entries, total_seen)`."""
    listed: list[_SkillEntry] = []
    seen_names: set[str] = set()
    total = 0

    for root_idx, root in enumerate(roots):
        rel_paths: list[str] = []
        _find_skills(root.path, "", 1, rel_paths)
        entries: list[_SkillEntry] = []
        for rel in rel_paths:
            if "/" in rel:
                cont, leaf = rel.rsplit("/", 1)
            else:
                cont, leaf = "", rel
            name, desc = _parse_frontmatter(root.path / rel / "SKILL.md")
            if not name:
                name = leaf
            if root.check_retired and (name in retired or leaf in retired):
                continue
            total += 1
            if name in seen_names:
                continue
            seen_names.add(name)
            entries.append(
                _SkillEntry(root_idx=root_idx, cont=cont, leaf=leaf, name=name, desc=desc)
            )
        entries.sort(key=lambda e: (e.cont != "", e.cont, e.leaf.lower(), e.leaf))
        listed.extend(entries)

    return listed, total


def _cut_description(desc: str, cap: int) -> str:
    if cap == 0 or not desc:
        return ""
    if len(desc) <= cap:
        return desc
    return desc[: max(0, cap - 3)].rstrip() + "..."


def _format_skills_text(
    roots: list[_SkillRoot],
    listed: list[_SkillEntry],
    header: str,
    when_phrase: str,
) -> tuple[str, int, bool]:
    """Render skills text within BUDGET_CHARS using the 160..60,0 ladder then tail drop."""
    scanned = ", ".join(r.disp for r in roots) if roots else "none (no skill directory exists)"
    if not listed:
        empty_text = (
            f"[skills-list] The aitools hook {HOOK_ID} found no skills {when_phrase} "
            f"(user rule delegation.md, D-DEL15). Skill directories scanned: {scanned}."
        )
        return empty_text, 0, False

    def _build(cap: int, show_count: int) -> str:
        out = [header]
        cur_root = -1
        cur_cont = ""
        for entry in listed[:show_count]:
            r = roots[entry.root_idx]
            if entry.root_idx != cur_root:
                out.append(f"{r.disp} ({r.label}; each skill is {r.disp}/<dir>/SKILL.md):")
                cur_root = entry.root_idx
                cur_cont = ""
            if entry.cont != cur_cont:
                out.append(
                    f"{r.disp}/{entry.cont} ({r.label}, nested; "
                    f"each skill is {r.disp}/{entry.cont}/<dir>/SKILL.md):"
                )
                cur_cont = entry.cont
            line = f"- {entry.name}"
            if entry.leaf != entry.name:
                line += f" [{entry.leaf}]"
            trimmed = _cut_description(entry.desc, cap)
            if trimmed:
                line += f": {trimmed}"
            out.append(line)
        n_more = len(listed) - show_count
        if n_more > 0:
            out.append(
                f"({n_more} more skills not listed: list the SKILL.md files under the directories above.)"
            )
        out.append(f"Skill directories scanned: {scanned}.")
        return "\n".join(out)

    cap_used = 160
    more_dropped = 0
    text = ""
    for cap in _DESC_CAPS:
        cap_used = cap
        text = _build(cap, len(listed))
        if len(text) <= BUDGET_CHARS:
            break

    if len(text) > BUDGET_CHARS:
        for show_count in range(len(listed) - 1, -1, -1):
            more_dropped = len(listed) - show_count
            text = _build(0, show_count)
            if len(text) <= BUDGET_CHARS:
                break

    shown = len(listed) - more_dropped
    truncated = cap_used != 160 or more_dropped > 0
    return text, shown, truncated


def _fallback_text(roots: list[_SkillRoot], when_phrase: str, reason: str) -> str:
    dirs = ", ".join(r.disp for r in roots) if roots else "none"
    return (
        f"[skills-list] The aitools hook {HOOK_ID} could not build the skills list "
        f"{when_phrase} ({reason}; user rule delegation.md, D-DEL15). Gather it "
        "yourself: list the SKILL.md files under the skill directories below (each "
        "skill is <directory>/<name>/SKILL.md, some one or two levels deeper), "
        "read the name and description in each file's frontmatter, and Read the "
        f"SKILL.md of every skill your task needs. Skill directories that exist: {dirs}."
    )


def _claim_grok_child_delivery(
    child_id: str,
    tmp_root: Path | None,
) -> tuple[bool, list[str]]:
    """Claim once-only delivery for a Grok child session using hardened ait_hooks.state.

    Returns `(should_deliver, log_lines)`.
    - Returns `(False, [])` on the fast path when a safe marker already exists or a
      parallel first tool call won the `O_EXCL` race.
    - On symlink / unsafe-mode / unwritable state dir (`B-2`), logs a warning,
      never touches the unsafe target, and returns `(True, warnings)` so the child
      still receives the skills list.
    """
    log_lines: list[str] = []
    mark_dir = state_dir_path(STATE_SUBDIR, tmp_root=tmp_root)
    marker_path = mark_dir / child_id

    if state_is_safe(mark_dir):
        try:
            if not marker_path.is_symlink() and marker_path.is_file():
                return False, []
        except OSError:
            pass

    try:
        safe_dir = ensure_state_dir(STATE_SUBDIR, tmp_root=tmp_root)
    except PermissionError as exc:
        log_lines.append(
            f"subagent-skills-list: refusing unsafe marker directory {mark_dir} ({exc}); "
            "the list is printed again at the next tool call"
        )
        return True, log_lines
    except OSError as exc:
        log_lines.append(
            f"subagent-skills-list: cannot create the marker directory {mark_dir} ({exc}); "
            "the list is printed again at the next tool call"
        )
        return True, log_lines

    marker = safe_dir / child_id
    try:
        claimed = claim_exclusive_marker(marker)
    except OSError as exc:
        log_lines.append(
            f"subagent-skills-list: cannot create the marker {marker} ({exc}); "
            "the list is printed again at the next tool call"
        )
        return True, log_lines

    if not claimed:
        try:
            if not marker.is_symlink() and marker.is_file():
                return False, []
        except OSError:
            pass
        log_lines.append(
            f"subagent-skills-list: marker path {marker} is not a regular file; "
            "the list is printed again at the next tool call"
        )
        return True, log_lines

    prune_warnings = prune_old_files(safe_dir, max_age_days=PRUNE_MAX_AGE_DAYS)
    for warn in prune_warnings:
        log_lines.append(f"subagent-skills-list: removing markers older than 7 days failed: {warn}")
    return True, log_lines


def _silent_allow() -> HookVerdict:
    return HookVerdict(hook_id=HOOK_ID, action="allow", mode="observe")


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Inject the runtime skills list strictly on child-scoped lifecycle events."""
    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}
    env = _effective_env(cfg)

    # Review Focus #6 invariant: NEVER fire on parent-scoped pre_tool_use!
    if event.event == "pre_tool_use":
        return _silent_allow()

    log_lines: list[str] = []
    if event.event == "subagent_start":
        telemetry_event = "SubagentStart"
        when_phrase = "when this subagent started"
        header = (
            f"[skills-list] Skills available to you, gathered {when_phrase} by the "
            f"aitools hook {HOOK_ID} (user rule delegation.md, D-DEL15). "
            "To use one, Read its SKILL.md and follow it."
        )
    elif event.event == "post_tool_use":
        # Grok Build child channel ONLY: requires non-empty subagent_context_type and usable child id.
        if not event.subagent_context_type:
            return _silent_allow()
        raw_child_id = event.session_id or env.get("GROK_SESSION_ID", "")
        safe_child_id = sanitize_token(raw_child_id, default="")
        if not safe_child_id:
            return _silent_allow()
        tmp_root = _tmp_root_from_config(cfg, env)
        should_deliver, state_logs = _claim_grok_child_delivery(safe_child_id, tmp_root)
        if not should_deliver:
            return _silent_allow()
        log_lines.extend(state_logs)
        telemetry_event = "PostToolUse"
        when_phrase = "at this subagent's first tool call"
        header = (
            f"[skills-list] Skills available to you, gathered {when_phrase} by the "
            f"aitools hook {HOOK_ID}, because Grok Build delivers no SubagentStart "
            "context (user rule delegation.md, D-DEL15). To use one, Read its "
            "SKILL.md and follow it."
        )
    elif event.harness == "antigravity" and event.event in ("session_start", "pre_model"):
        # Gated until Task 14 live canary confirms child firing on Antigravity.
        if not bool(cfg.get("antigravity_enabled", False)):
            return _silent_allow()
        if event.event == "pre_model" and event.invocation_num != 0:
            return _silent_allow()
        telemetry_event = "SessionStart" if event.event == "session_start" else "PreInvocation"
        when_phrase = (
            "when this session started"
            if event.event == "session_start"
            else "at the start of this invocation"
        )
        header = (
            f"[skills-list] Skills available to you, gathered {when_phrase} by the "
            f"aitools hook {HOOK_ID} (user rule delegation.md, D-DEL15). "
            "To use one, Read its SKILL.md and follow it."
        )
    else:
        return _silent_allow()

    home = _resolve_home(ctx, cfg)
    project_root = _resolve_project_root(event, ctx, env)
    roots = _discover_roots(home, project_root, env)

    try:
        retired = _load_retired_skills(home)
        listed, total = _collect_skills(roots, retired)
        text, shown, truncated = _format_skills_text(roots, listed, header, when_phrase)
    except Exception as exc:  # noqa: BLE001 -- always emit fallback context, never fail hook
        reason = f"the scan failed: {exc}"
        fb_text = _fallback_text(roots, when_phrase, reason)
        log_lines.append(f"subagent-skills-list: {reason}")
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="observe",
            context=fb_text,
            telemetry=[
                {
                    "type": "hook_fire",
                    "src": "ssl",
                    "event": telemetry_event,
                    "d": {
                        "skills": 0,
                        "total": 0,
                        "chars": len(fb_text),
                        "truncated": 0,
                        "fallback": 1,
                    },
                }
            ],
            log_lines=log_lines,
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="observe",
        context=text,
        telemetry=[
            {
                "type": "hook_fire",
                "src": "ssl",
                "event": telemetry_event,
                "d": {
                    "skills": shown,
                    "total": total,
                    "chars": len(text),
                    "truncated": 1 if truncated else 0,
                },
            }
        ],
        log_lines=log_lines,
    )


__all__ = [
    "BUDGET_CHARS",
    "HOOK_ID",
    "MAX_SCAN_DEPTH",
    "PRUNE_MAX_AGE_DAYS",
    "STATE_SUBDIR",
    "evaluate",
]
