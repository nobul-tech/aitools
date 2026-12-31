"""ait_hooks.hooks.delegation_duty_guard -- universal subagent delegation-duty guard.

Intent:
    Purpose: Score `event.prompt` on every subagent launch (`capability == "subagent"`
    across Claude Code `Agent|Task`, Grok Build `spawn_subagent`, Antigravity
    `invoke_subagent`, Cursor `Task`/`subagentStart`, and Codex `spawn_agent`)
    against the ten `/delegate` v3.8 duty elements via `ait_hooks.lib.delegation_scorer`,
    run observe-mode `#270` mission-brief auditing (`audit_mission_brief()` using
    `ait_hooks.lib.brief_parser` and `ait_hooks.lib.path_walk.resolve_safe_path`),
    stay completely silent (`context=""`)
    on passing 10/10 launches with zero advisories/warnings (`#271`) while still
    emitting `delegation` telemetry (`src: "ddg"`), and return concise zero-path
    targeted guidance or non-blocking advisories when elements are missing or
    `#269`/`#270` checks fire. On harnesses listed in `config.model_policy`
    (Claude Code `Agent|Task`), `check_model_policy()` adds decision D-DEL17
    advisories (`no-model`, `other-model`, `superseded-type`, `other-effort`,
    `alias-unset`, `alias-other`) and `d.model_policy` telemetry; they never
    block, in any mode.
    Scope: Event filtering, prompt presence detection, delegation scoring,
    observe-mode mission-brief auditing, the advisory model-policy check (reads
    the alias variable from `os.environ`), message formatting, and telemetry
    record construction. NOT workflow script AST/lexer checking
    (`workflow-delegation-guard.sh`), or harness wire formatting (`adapters/`).
    Audience: `ait_hooks.registry`, `dispatch.py`, and guard tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import stat
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ait_hooks.ir import CanonicalEvent, HookVerdict, Mode
from ait_hooks.lib.brief_parser import (
    expand_user_scope_bare_ref,
    extract_rc_path_refs,
    is_mandatory_full_instruction,
    is_user_scope_item,
    iter_required_context_lines,
    locate_mission_brief,
    parse_dir_spec,
    resolve_brief_path,
    split_rc_line,
)
from ait_hooks.lib.delegation_scorer import (
    DEFAULT_MAX_CHARS,
    DUTY_TOTAL,
    has_unnegated_foreign_cursor_agents,
    is_non_cursor_harness,
    score_delegation_prompt,
)
from ait_hooks.lib.path_walk import resolve_safe_path
from ait_hooks.runtime import RuntimeContext

HOOK_ID = "delegation-duty-guard"

# #271: Zero hardcoded file paths; directs loading/following /delegate recursively.
REMINDER = (
    "[delegation-guard] Load and follow /delegate before every subagent or "
    "workflow launch, and pass that duty down recursively."
)

DEFAULT_BRIEF_READ_IN_FULL_WARN_BYTES = 81920  # 80 KB (Commander RFI 4)
MAX_BRIEF_READ_BYTES = 131072  # 128 KB cap on brief read
MAX_BRIEF_STAT_CALLS = 100  # Bounded os.stat() budget
FRONTMATTER_PEEK_BYTES = 512  # Bounded YAML frontmatter peek

_PROMPT_KEYS: tuple[str, ...] = ("prompt", "Prompt", "task")

# D-DEL17 model policy: the native launch tools it checks, per harness. Grok Build
# `spawn_subagent` payloads also arrive through the claude-code compat path; they are
# not Claude Code launches, so they are skipped.
_MODEL_POLICY_LAUNCH_TOOLS: dict[str, frozenset[str]] = {
    "claude-code": frozenset({"Agent", "Task"}),
}
# Cursor also runs the hooks of ~/.claude/settings.json as harness claude-code and names
# its launch tool Task; these signals (the same ones ait_hooks.dedup checks) mark it.
_MODEL_POLICY_CURSOR_ENV_VARS: tuple[str, ...] = (
    "CURSOR_PLUGIN_ROOT",
    "CURSOR_VERSION",
    "CURSOR_PROJECT_DIR",
)

_MODIFIED_RULES_RE = re.compile(
    r"^\s*(?:[-*]\s+)?modified_rules\s*:\s*(.*)$",
    re.IGNORECASE,
)
_ANY_H2_RE = re.compile(r"^##\s+")
_TRIGGER_ALWAYS_ON_RE = re.compile(r"^\s*trigger\s*:\s*always_on\s*$", re.IGNORECASE)
_PATHS_KEY_RE = re.compile(r"^\s*paths\s*:", re.IGNORECASE)


@dataclass(frozen=True)
class BriefAuditResult:
    """Observe-mode audit result for a referenced mission brief (#270)."""

    brief_path: str = ""
    read_in_full_bytes: int = 0
    stat_count: int = 0
    warnings: list[str] = field(default_factory=list)


def _mapping_has_prompt_key(mapping: Mapping[str, Any]) -> bool:
    for key in _PROMPT_KEYS:
        if key in mapping and isinstance(mapping.get(key), str):
            return True
    return False


def _has_explicit_empty_prompt(raw: Mapping[str, Any]) -> bool:
    """Return True if raw payload explicitly supplies a string prompt/task key."""
    if not isinstance(raw, Mapping) or not raw:
        return False

    for container_key in ("tool_input", "toolInput", "input"):
        container = raw.get(container_key)
        if isinstance(container, Mapping) and _mapping_has_prompt_key(container):
            return True

    tool_call = raw.get("toolCall")
    if isinstance(tool_call, Mapping):
        args = tool_call.get("args")
        if isinstance(args, Mapping):
            if _mapping_has_prompt_key(args):
                return True
            subagents = args.get("Subagents") or args.get("subagents")
            if isinstance(subagents, list):
                for item in subagents:
                    if isinstance(item, Mapping) and _mapping_has_prompt_key(item):
                        return True

    return _mapping_has_prompt_key(raw)


def _positive_int_from_config(config: Mapping[str, Any], key: str, default: int) -> int:
    raw = config.get(key)
    if isinstance(raw, int) and not isinstance(raw, bool) and raw > 0:
        return raw
    return default


def _normalize_rel_key(raw: str) -> str:
    norm = raw.strip().strip("`'\"()[]").replace("\\", "/")
    while norm.startswith("./"):
        norm = norm[2:]
    return norm.lower()


def _parse_modified_rules(
    brief_text: str,
    *,
    home: Path,
    project_root: Path | None,
    cwd: Path | None,
) -> tuple[set[str], set[Path]]:
    """Parse `modified_rules:` inline CSV or indented bullet list from brief text."""
    raw_items: list[str] = []
    lines = brief_text.splitlines()
    idx = 0
    while idx < len(lines):
        m = _MODIFIED_RULES_RE.match(lines[idx])
        if m is None:
            idx += 1
            continue
        inline = m.group(1).strip()
        if inline and inline.lower() not in ("none", "[]", "n/a", "-", "null"):
            for part in inline.split(","):
                item = part.strip().strip("`'\"[]")
                if item and item.lower() not in ("none", "n/a"):
                    raw_items.append(item)
        idx += 1
        while idx < len(lines):
            sub = lines[idx]
            if not sub.strip() or _ANY_H2_RE.match(sub):
                break
            sub_m = re.match(r"^\s+[-*]\s+(.+)$", sub)
            if sub_m is None:
                break
            item = sub_m.group(1).strip().strip("`'\"")
            if item and item.lower() not in ("none", "n/a"):
                raw_items.append(item)
            idx += 1

    norm_keys: set[str] = set()
    resolved_paths: set[Path] = set()
    bases: tuple[Path | str | None, ...] = (project_root, cwd, None)
    for item in raw_items:
        key = _normalize_rel_key(item)
        if key:
            norm_keys.add(key)
        resolved = resolve_brief_path(item, home=home, bases=bases, must_exist=True)
        if resolved is not None:
            resolved_paths.add(resolved)
            try:
                resolved_paths.add(resolved.resolve())
            except OSError:
                pass
    return norm_keys, resolved_paths


def _resolve_rc_targets(
    refs: list[str],
    *,
    is_user_scope_line: bool,
    home: Path,
    project_root: Path | None,
    cwd: Path | None,
    max_remaining: int,
) -> list[Path]:
    """Resolve `required-context` path refs (files, dirs, or `*.md` globs) safely."""
    out: list[Path] = []
    bases: tuple[Path | str | None, ...] = (project_root, cwd, None)

    for raw_ref in refs:
        if len(out) >= max_remaining:
            break

        mapped_ref = expand_user_scope_bare_ref(raw_ref, is_user_scope=is_user_scope_line)
        if mapped_ref is None:
            continue

        target_str, _is_dir_spec, only_md = parse_dir_spec(mapped_ref)
        resolved = resolve_brief_path(target_str, home=home, bases=bases, must_exist=True)
        if resolved is None:
            continue

        try:
            st = os.stat(resolved)
        except OSError:
            continue

        if stat.S_ISDIR(st.st_mode):
            try:
                children = sorted(resolved.iterdir(), key=lambda p: p.name)
            except OSError:
                continue
            for child in children:
                if len(out) >= max_remaining:
                    break
                cname = child.name
                if ".bak." in cname or cname.endswith(".tmpmv"):
                    continue
                if only_md and not cname.lower().endswith(".md"):
                    continue
                resolved_child = resolve_safe_path(cname, str(resolved), must_exist=True)
                if resolved_child is not None:
                    out.append(resolved_child)
        elif stat.S_ISREG(st.st_mode):
            out.append(resolved)

    return out


def _read_frontmatter_lines(path: Path) -> list[str]:
    """Read at most `FRONTMATTER_PEEK_BYTES` and return YAML frontmatter lines (if present)."""
    try:
        with open(path, "rb") as fh:
            head = fh.read(FRONTMATTER_PEEK_BYTES).decode("utf-8", errors="replace")
    except OSError:
        return []
    lines = head.splitlines()
    if not lines or lines[0].strip() != "---":
        return []
    fm_lines: list[str] = []
    for line in lines[1:]:
        if line.strip() == "---":
            break
        fm_lines.append(line)
    return fm_lines


def _safe_relative_posix(resolved: Path, base: Path | None) -> str | None:
    """Return `resolved` relative to `base` in POSIX form, normalizing 8.3/symlink aliases."""
    if base is None:
        return None
    try:
        return resolved.relative_to(base).as_posix()
    except ValueError:
        pass
    try:
        return resolved.resolve().relative_to(base.resolve()).as_posix()
    except (OSError, ValueError):
        return None


def _is_modified_rule(
    resolved: Path,
    *,
    project_root: Path | None,
    mod_keys: set[str],
    mod_paths: set[Path],
) -> bool:
    if resolved in mod_paths:
        return True
    try:
        if resolved.resolve() in mod_paths:
            return True
    except OSError:
        pass
    rel = _safe_relative_posix(resolved, project_root)
    if rel is not None and rel.lower() in mod_keys:
        return True
    if resolved.name.lower() in mod_keys:
        return True
    return False


def _duplicate_auto_loaded_label(
    resolved: Path,
    *,
    harness: str,
    subagent_type: str,
    project_root: Path | None,
    home: Path | None,
) -> str | None:
    """Return a concise label if `resolved` is already natively injected on `harness`."""
    h = harness.strip().lower()
    if not h:
        return None

    rel_project = _safe_relative_posix(resolved, project_root)
    rel_project_lower = rel_project.lower() if rel_project is not None else ""

    rel_home = _safe_relative_posix(resolved, home)
    rel_home_lower = rel_home.lower() if rel_home is not None else ""

    if h == "antigravity":
        if rel_home_lower == ".gemini/gemini.md":
            return "~/.gemini/GEMINI.md"
        if rel_home_lower == ".gemini/config/agents.md":
            return "~/.gemini/config/AGENTS.md"
        if rel_home_lower == ".gemini/config/gemini.md":
            return "~/.gemini/config/GEMINI.md"
        if rel_home_lower == ".gemini/config/rules/agents.md":
            return "~/.gemini/config/rules/AGENTS.md"
        if rel_home_lower.startswith(".gemini/config/rules/") and rel_home_lower.endswith(".md"):
            fm = _read_frontmatter_lines(resolved)
            if any(_TRIGGER_ALWAYS_ON_RE.match(line) for line in fm):
                return f"~/{rel_home}" if rel_home else resolved.name
            return None
        if rel_project_lower in ("agents.md", "gemini.md"):
            return resolved.name
        if rel_project_lower.startswith(".agents/rules/") and rel_project_lower.endswith(".md"):
            fm = _read_frontmatter_lines(resolved)
            if any(_TRIGGER_ALWAYS_ON_RE.match(line) for line in fm):
                return rel_project or resolved.name
            return None
        sub = subagent_type.strip().lower()
        if sub and (
            rel_project_lower == f".agents/agents/{sub}.md"
            or rel_project_lower == f"agents/prompts/{sub}.md"
        ):
            return rel_project or resolved.name
        return None

    if h == "claude-code":
        if subagent_type.strip().lower() in ("explore", "plan"):
            return None
        if rel_home_lower == ".claude/claude.md":
            return "~/.claude/CLAUDE.md"
        if rel_project_lower == "claude.md":
            return "CLAUDE.md"
        is_user_cc_rule = rel_home_lower.startswith(".claude/rules/") and rel_home_lower.endswith(".md")
        is_repo_cc_rule = rel_project_lower.startswith(".claude/rules/") and rel_project_lower.endswith(".md")
        if is_user_cc_rule or is_repo_cc_rule:
            fm = _read_frontmatter_lines(resolved)
            if any(_PATHS_KEY_RE.match(line) for line in fm):
                return None
            return f"~/{rel_home}" if is_user_cc_rule and rel_home else (rel_project or resolved.name)
        return None

    if h == "opencode":
        if rel_home_lower == ".config/opencode/agents.md":
            return "~/.config/opencode/AGENTS.md"
        if rel_project_lower == "agents.md":
            return resolved.name
        if rel_home_lower.startswith(".aitools/rules/") and rel_home_lower.endswith(".md"):
            return f"~/{rel_home}" if rel_home else resolved.name
        return None

    return None


def audit_mission_brief(
    prompt: str,
    *,
    harness: str,
    subagent_type: str = "",
    project_root: Path | None = None,
    cwd: Path | None = None,
    home: Path | None = None,
    warn_bytes: int = DEFAULT_BRIEF_READ_IN_FULL_WARN_BYTES,
    max_chars: int = DEFAULT_MAX_CHARS,
) -> BriefAuditResult:
    """Observe-mode audit of the mission brief referenced by `prompt` (#270).

    Never raises and never blocks. Uses `resolve_safe_path()` (Batch 1), caps
    brief reading at 128 KB and `os.stat()` calls at 100, and checks:
      1. Deduplicated `read in full` / `read as system instructions` byte total vs `warn_bytes`.
      2. Verbatim `<user_rules>` / self-prompt duplicates respecting `modified_rules:`.
      3. Negation-aware foreign `.cursor/AGENTS.md` references on non-Cursor harnesses.
    """
    raw_text = prompt if isinstance(prompt, str) else ""
    text = raw_text[:max_chars] if max_chars > 0 else ""
    effective_home = home if home is not None else Path.home()

    brief_path = locate_mission_brief(
        text,
        home=effective_home,
        cwd=cwd,
        project_root=project_root,
    )
    if brief_path is None:
        return BriefAuditResult()

    try:
        with open(brief_path, "rb") as fh:
            brief_text = fh.read(MAX_BRIEF_READ_BYTES).decode("utf-8", errors="replace")
    except OSError:
        return BriefAuditResult()

    resolved_project: Path | None = None
    if project_root is not None:
        try:
            resolved_project = project_root.resolve()
        except OSError:
            resolved_project = project_root

    resolved_home: Path | None = None
    try:
        resolved_home = effective_home.resolve()
    except OSError:
        resolved_home = effective_home

    mod_keys, mod_paths = _parse_modified_rules(
        brief_text,
        home=resolved_home,
        project_root=resolved_project,
        cwd=cwd,
    )

    seen_files: set[Path] = set()
    stat_count = 0
    read_in_full_bytes = 0
    dup_labels: list[str] = []
    seen_dup_labels: set[str] = set()
    foreign_cursor_flagged = False
    non_cursor = is_non_cursor_harness(harness)

    for line in iter_required_context_lines(brief_text):
        if non_cursor and not foreign_cursor_flagged and has_unnegated_foreign_cursor_agents(line):
            foreign_cursor_flagged = True

        parts = split_rc_line(line)
        if parts is None:
            continue
        item_part, instr_part = parts

        if not is_mandatory_full_instruction(instr_part):
            continue

        refs = extract_rc_path_refs(item_part, instr_part)
        if not refs:
            continue

        remaining = MAX_BRIEF_STAT_CALLS - stat_count
        if remaining <= 0:
            continue

        targets = _resolve_rc_targets(
            refs,
            is_user_scope_line=is_user_scope_item(item_part),
            home=resolved_home,
            project_root=resolved_project,
            cwd=cwd,
            max_remaining=remaining,
        )
        for resolved_file in targets:
            if resolved_file in seen_files:
                continue
            if stat_count >= MAX_BRIEF_STAT_CALLS:
                break
            seen_files.add(resolved_file)
            stat_count += 1
            try:
                st = os.stat(resolved_file)
            except OSError:
                continue
            if not stat.S_ISREG(st.st_mode):
                continue
            read_in_full_bytes += st.st_size

            if _is_modified_rule(
                resolved_file,
                project_root=resolved_project,
                mod_keys=mod_keys,
                mod_paths=mod_paths,
            ):
                continue

            dup_label = _duplicate_auto_loaded_label(
                resolved_file,
                harness=harness,
                subagent_type=subagent_type,
                project_root=resolved_project,
                home=resolved_home,
            )
            if dup_label is not None and dup_label not in seen_dup_labels:
                seen_dup_labels.add(dup_label)
                dup_labels.append(dup_label)

    warnings: list[str] = []
    if read_in_full_bytes > warn_bytes:
        warnings.append(
            f"Brief read-in-full budget: {read_in_full_bytes} bytes exceeds "
            f"{warn_bytes}-byte threshold; move orientation files to "
            "'develop understanding' or 'read frontmatter only'."
        )
    if dup_labels:
        warnings.append(
            f"Duplicate auto-loaded rule/prompt on {harness}: {', '.join(dup_labels)} "
            "(already injected natively; omit unless listed in modified_rules:)."
        )
    if foreign_cursor_flagged:
        warnings.append(
            f"Foreign-harness reference: .cursor/AGENTS.md is Cursor-specific "
            f"and should not be loaded on {harness}."
        )

    return BriefAuditResult(
        brief_path=str(brief_path),
        read_in_full_bytes=read_in_full_bytes,
        stat_count=stat_count,
        warnings=warnings,
    )


@dataclass(frozen=True)
class ModelPolicyResult:
    """D-DEL17 model-policy findings for one subagent launch (advisory only, never blocks)."""

    codes: list[str] = field(default_factory=list)
    lines: list[str] = field(default_factory=list)
    detail: dict[str, str] = field(default_factory=dict)


def _tool_input_of(raw: Mapping[str, Any]) -> Mapping[str, Any]:
    if not isinstance(raw, Mapping):
        return {}
    for key in ("tool_input", "toolInput"):
        container = raw.get(key)
        if isinstance(container, Mapping):
            return container
    return {}


def _param_text(value: Any) -> str:
    if value is None:
        return ""
    return value.strip() if isinstance(value, str) else str(value).strip()


def _str_list(value: Any) -> list[str]:
    if not isinstance(value, list):
        return []
    return [item.strip().lower() for item in value if isinstance(item, str) and item.strip()]


def check_model_policy(
    event: CanonicalEvent,
    policy: Any,
    environ: Mapping[str, str],
) -> ModelPolicyResult | None:
    """Check one launch against `config.model_policy` (decision D-DEL17).

    Returns None when the policy is absent or malformed, the harness is not
    listed, or the launch is not a native launch of that harness (a Grok Build
    `spawn_subagent` arriving through the Claude Code compat path is skipped).
    Otherwise returns finding codes (`no-model`, `other-model`,
    `superseded-type`, `other-effort`, `alias-unset`, `alias-other`), one
    zero-path advisory line per code, and the `d.model_policy` telemetry detail.
    """
    if not isinstance(policy, Mapping):
        return None
    harness = event.harness.strip().lower()
    if harness not in _str_list(policy.get("harnesses")):
        return None
    launch_tools = _MODEL_POLICY_LAUNCH_TOOLS.get(harness)
    if launch_tools is not None and event.native_tool not in launch_tools:
        return None
    if harness == "claude-code" and any(
        _param_text(environ.get(name, "")) for name in _MODEL_POLICY_CURSOR_ENV_VARS
    ):
        return None

    rule = _param_text(policy.get("rule")) or "model policy"
    want_model = _param_text(policy.get("model"))
    want_effort = _param_text(policy.get("effort"))
    alias_env = _param_text(policy.get("alias_env"))
    alias_model = _param_text(policy.get("alias_model"))
    superseded = _str_list(policy.get("superseded_types"))

    tool_input = _tool_input_of(event.raw)
    model = _param_text(tool_input.get("model"))
    effort_present = "effort" in tool_input
    effort = _param_text(tool_input.get("effort")) if effort_present else ""
    subagent_type = _param_text(tool_input.get("subagent_type")) or _param_text(event.subagent_type)
    alias_value = _param_text(environ.get(alias_env, "")) if alias_env else ""

    prefix = f"model policy ({rule}):"
    launch_fix = (
        f'launch general-purpose with model: "{want_model}" and effort: "{want_effort}".'
        if want_model and want_effort
        else f'launch general-purpose with model: "{want_model}".'
    )
    # The user settings are the user's: the line asks for a report, not a change (RFC 0006 B.1).
    wanted = f"{alias_env}={alias_model}" if alias_model else alias_env
    env_fix = (
        f"the user settings env needs {wanted} and a session restart; "
        "report it to your delegating agent or the user, do not change it yourself."
    )

    codes: list[str] = []
    lines: list[str] = []
    if want_model:
        if not model:
            codes.append("no-model")
            lines.append(f"{prefix} this launch passes no model parameter; {launch_fix}")
        elif model.lower() != want_model.lower():
            codes.append("other-model")
            lines.append(
                f'{prefix} this launch passes model "{model}", not "{want_model}"; {launch_fix}'
            )
    if subagent_type and subagent_type.lower() in superseded:
        codes.append("superseded-type")
        lines.append(
            f'{prefix} agent type "{subagent_type}" is superseded; {launch_fix}'
        )
    if want_effort and effort_present and effort.lower() != want_effort.lower():
        codes.append("other-effort")
        lines.append(
            f'{prefix} this launch passes effort "{effort}", not "{want_effort}"; {launch_fix}'
        )
    if alias_env:
        if not alias_value:
            codes.append("alias-unset")
            lines.append(
                f'{prefix} {alias_env} is not set, so the "{want_model or "opus"}" alias runs '
                f"the newest Opus, not {alias_model or 'the pinned model'}; {env_fix}"
            )
        elif alias_model and alias_value != alias_model:
            codes.append("alias-other")
            lines.append(
                f'{prefix} {alias_env} is "{alias_value}", so the "{want_model or "opus"}" alias '
                f"does not run {alias_model}; {env_fix}"
            )

    detail = {
        "result": ",".join(codes) if codes else "ok",
        "model": model,
        "effort": effort,
        "subagent_type": subagent_type,
        "alias": alias_value,
    }
    return ModelPolicyResult(codes=codes, lines=lines, detail=detail)


def evaluate(
    event: CanonicalEvent,
    ctx: RuntimeContext,
    config: dict[str, Any],
) -> HookVerdict:
    """Evaluate a subagent launch event against ten duty elements and observe-mode brief audit."""
    cfg: Mapping[str, Any] = config if isinstance(config, Mapping) else {}
    mode: Mode = "enforce" if cfg.get("mode") == "enforce" else "observe"

    if event.capability != "subagent":
        return HookVerdict(hook_id=HOOK_ID, action="allow", mode=mode)

    tool = event.native_tool or "subagent"
    model_policy = check_model_policy(event, cfg.get("model_policy"), os.environ)
    model_notes = list(model_policy.lines) if model_policy is not None else []

    if not event.prompt and not _has_explicit_empty_prompt(event.raw):
        msg_lines = [
            REMINDER,
            f"[delegation-guard] {tool}: no prompt in the input; duty elements not checked.",
        ]
        msg_lines.extend(f"[delegation-guard] {tool} advisory: {note}" for note in model_notes)
        msg = "\n".join(msg_lines)
        np_detail: dict[str, Any] = {
            "score": 0,
            "total": DUTY_TOTAL,
            "missing": "",
            "mode": mode,
            "tool": tool,
            "checked": 0,
        }
        if model_policy is not None:
            np_detail["model_policy"] = model_policy.detail
        telemetry = [{"type": "delegation", "src": "ddg", "d": np_detail}]
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode=mode,
            context=msg,
            telemetry=telemetry,
            metadata={"score": 0, "total": DUTY_TOTAL, "missing": [], "checked": 0},
        )

    max_chars = _positive_int_from_config(cfg, "max_chars", DEFAULT_MAX_CHARS)
    warn_bytes = _positive_int_from_config(
        cfg,
        "brief_read_in_full_warn_bytes",
        DEFAULT_BRIEF_READ_IN_FULL_WARN_BYTES,
    )

    res = score_delegation_prompt(event.prompt, max_chars=max_chars, harness=event.harness)
    event_cwd = ctx.cwd if ctx.cwd is not None else (Path(event.cwd) if event.cwd else None)
    brief_audit = audit_mission_brief(
        event.prompt,
        harness=event.harness,
        subagent_type=event.subagent_type,
        project_root=ctx.project_root,
        cwd=event_cwd,
        home=ctx.home,
        warn_bytes=warn_bytes,
        max_chars=max_chars,
    )

    # Deduplicate advisories and brief warnings (e.g. .cursor/AGENTS.md in both prompt and brief)
    prompt_advisories = list(res.advisories)
    seen_notes: set[str] = set(prompt_advisories)
    brief_warnings: list[str] = []
    for warning in brief_audit.warnings:
        if warning not in seen_notes:
            seen_notes.add(warning)
            brief_warnings.append(warning)

    all_notes = [*prompt_advisories, *brief_warnings, *model_notes]
    missing_csv = ",".join(res.missing)

    detail: dict[str, Any] = {
        "score": res.score,
        "total": res.total,
        "missing": missing_csv,
        "mode": mode,
        "tool": tool,
        "checked": 1,
    }
    if model_policy is not None:
        detail["model_policy"] = model_policy.detail
    if prompt_advisories:
        detail["advisories"] = prompt_advisories
    if brief_audit.brief_path:
        detail["brief_bytes"] = brief_audit.read_in_full_bytes
    if brief_warnings:
        detail["brief_warnings"] = brief_warnings

    telemetry = [{"type": "delegation", "src": "ddg", "d": detail}]
    meta: dict[str, Any] = {
        "score": res.score,
        "total": res.total,
        "missing": list(res.missing),
        "checked": 1,
        "advisories": prompt_advisories,
        "brief_bytes": brief_audit.read_in_full_bytes,
        "brief_warnings": brief_warnings,
    }

    # Passing 10/10 score: quiet-on-pass (#271) when 0 advisories & 0 brief warnings;
    # otherwise emit strictly non-blocking observe advisories (even in enforce mode).
    if res.score >= res.total or not res.missing:
        if not all_notes:
            return HookVerdict(
                hook_id=HOOK_ID,
                action="allow",
                mode=mode,
                context="",
                telemetry=telemetry,
                metadata=meta,
            )
        advisory_msg = "\n".join(
            f"[delegation-guard] {tool} advisory: {note}" for note in all_notes
        )
        return HookVerdict(
            hook_id=HOOK_ID,
            action="allow",
            mode="observe",
            context=advisory_msg,
            telemetry=telemetry,
            metadata=meta,
        )

    # Missing elements: concise, targeted, zero-path guidance pointing to /delegate (#271).
    lines = [
        f"[delegation-guard] {tool}: {res.score}/{res.total} duty elements. "
        f"Missing: {missing_csv}. {res.guidance} See the /delegate skill."
    ]
    for note in all_notes:
        lines.append(f"[delegation-guard] {tool} advisory: {note}")
    msg = "\n".join(lines)

    if mode == "enforce":
        return HookVerdict(
            hook_id=HOOK_ID,
            action="deny",
            mode="enforce",
            reason=msg,
            context="",
            telemetry=telemetry,
            metadata=meta,
        )

    return HookVerdict(
        hook_id=HOOK_ID,
        action="allow",
        mode="observe",
        context=msg,
        telemetry=telemetry,
        metadata=meta,
    )


__all__ = [
    "BriefAuditResult",
    "DEFAULT_BRIEF_READ_IN_FULL_WARN_BYTES",
    "FRONTMATTER_PEEK_BYTES",
    "HOOK_ID",
    "MAX_BRIEF_READ_BYTES",
    "MAX_BRIEF_STAT_CALLS",
    "ModelPolicyResult",
    "REMINDER",
    "audit_mission_brief",
    "check_model_policy",
    "evaluate",
]
