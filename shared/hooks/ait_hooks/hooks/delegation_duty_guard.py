"""ait_hooks.hooks.delegation_duty_guard -- universal subagent delegation-duty guard.

Intent:
    Purpose: Score `event.prompt` on every subagent launch (`capability == "subagent"`
    across Claude Code `Agent|Task`, Grok Build `spawn_subagent`, Antigravity
    `invoke_subagent`, Cursor `Task`/`subagentStart`, and Codex `spawn_agent`)
    against the ten `/delegate` v3.8 duty elements via `ait_hooks.lib.delegation_scorer`,
    run observe-mode `#270` mission-brief auditing (`audit_mission_brief()` using
    `ait_hooks.lib.path_walk.resolve_safe_path`), stay completely silent (`context=""`)
    on passing 10/10 launches with zero advisories/warnings (`#271`) while still
    emitting `delegation` telemetry (`src: "ddg"`), and return concise zero-path
    targeted guidance or non-blocking advisories when elements are missing or
    `#269`/`#270` checks fire.
    Scope: Event filtering, prompt presence detection, delegation scoring,
    observe-mode mission-brief auditing, message formatting, and telemetry record
    construction. NOT workflow script AST/lexer checking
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

_BRIEF_TOKEN_RE = re.compile(
    r"""(?:^|[\s"'`(<=:])([^\s"'`<>()\[\]]+-brief\.md)\b""",
    re.IGNORECASE,
)
_BRIEF_LINE_RE = re.compile(r"([^\r\n\"'`<>]+-brief\.md)\s*$", re.IGNORECASE)
_MODIFIED_RULES_RE = re.compile(
    r"^\s*(?:[-*]\s+)?modified_rules\s*:\s*(.*)$",
    re.IGNORECASE,
)
_REQ_CONTEXT_HEADING_RE = re.compile(r"^##\s+required-context\b", re.IGNORECASE)
_ANY_H2_RE = re.compile(r"^##\s+")
_RC_PREFIX_RE = re.compile(
    r"^\s*(?:[-*]\s+)?(?:(?:[0-9a-f]{4}-)?RC\d{3}\s*:\s*|\d+\.\s+)",
    re.IGNORECASE,
)
_DASH_SPLIT_RE = re.compile(r"\s+(?:—|–|--|-)\s+")
_MANDATORY_FULL_READ_RE = re.compile(
    r"\bread\s+(?:in\s+full|as\s+system\s+instructions)\b",
    re.IGNORECASE,
)
_NON_FULL_READ_RE = re.compile(
    r"\b(?:develop\s+understanding|read\s+frontmatter\s+only)\b",
    re.IGNORECASE,
)
_BACKTICK_RE = re.compile(r"`([^`\n]+)`")
_BRACE_RE = re.compile(r"^(.*)\{([^{}]+)\}(.*)$")
_PATH_TOKEN_RE = re.compile(
    r"(?:~[/\\]|%USERPROFILE%[/\\]|[A-Za-z]:[/\\]|\.{1,2}[/\\]|/|[^\s\"'`()\[\],;:]+[/\\])"
    r"[^\s\"'`()\[\],;:]*|"
    r"\b[A-Za-z0-9_.-]+\.(?:md|py|sh|ps1|pl|json|ya?ml|toml|txt|ts|js)\b",
    re.IGNORECASE,
)
_SKIP_GLOB_TOKEN_RE = re.compile(r"^\*(?:\.[A-Za-z0-9_*.-]+)?$")
_TRIGGER_ALWAYS_ON_RE = re.compile(r"^\s*trigger\s*:\s*always_on\s*$", re.IGNORECASE)
_PATHS_KEY_RE = re.compile(r"^\s*paths\s*:", re.IGNORECASE)
_USER_SCOPE_RE = re.compile(r"\buser-scope\b", re.IGNORECASE)
_USER_PROFILE_PREFIX_RE = re.compile(r"^%USERPROFILE%[/\\]", re.IGNORECASE)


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

    for container_key in ("tool_input", "toolInput"):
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


def _expand_home_prefix(raw_path: str, home: Path) -> str:
    """Expand leading `~/`, `~\\`, or `%USERPROFILE%\\` against explicit `home`."""
    if raw_path.startswith("~/") or raw_path.startswith("~\\"):
        return str(home) + "/" + raw_path[2:]
    if _USER_PROFILE_PREFIX_RE.match(raw_path):
        return str(home) + "/" + raw_path[len("%USERPROFILE%/") :]
    return raw_path


def _resolve_existing_path(
    raw_path: str,
    *,
    home: Path,
    bases: tuple[Path | None, ...],
) -> Path | None:
    """Resolve `raw_path` safely via `resolve_safe_path` against ordered base dirs."""
    cleaned = raw_path.strip().strip("`'\"()[]<>,;:")
    if not cleaned or "<" in cleaned or ">" in cleaned:
        return None
    expanded = _expand_home_prefix(cleaned, home)

    tried_empty = False
    for base in bases:
        base_str = str(base) if base is not None else ""
        if not base_str:
            if tried_empty:
                continue
            tried_empty = True
        resolved = resolve_safe_path(expanded, base_str, must_exist=True)
        if resolved is not None:
            return resolved
    return None


def _locate_mission_brief(
    text: str,
    *,
    home: Path,
    cwd: Path | None,
    project_root: Path | None,
) -> Path | None:
    """Extract and safely resolve the referenced `*-brief.md` path from `text`."""
    if "-brief.md" not in text.lower():
        return None

    candidates: list[str] = []
    for match in _BRIEF_TOKEN_RE.finditer(text):
        candidates.append(match.group(1))
        if len(candidates) >= 10:
            break

    if not candidates:
        for line in text.splitlines():
            if "-brief.md" not in line.lower():
                continue
            m = _BRIEF_LINE_RE.search(line.strip())
            if m is not None:
                tail = m.group(1).strip()
                if ": " in tail:
                    tail = tail.rsplit(": ", 1)[-1].strip()
                candidates.append(tail)
                if len(candidates) >= 10:
                    break

    bases = (cwd, project_root, None)
    for raw_cand in candidates:
        resolved = _resolve_existing_path(raw_cand, home=home, bases=bases)
        if resolved is None:
            continue
        try:
            st = os.stat(resolved)
        except OSError:
            continue
        if stat.S_ISREG(st.st_mode):
            return resolved
    return None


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
                tok = part.strip().strip("`'\"[]")
                if tok and tok.lower() not in ("none", "n/a"):
                    raw_items.append(tok)
        idx += 1
        while idx < len(lines):
            sub = lines[idx]
            if not sub.strip() or _ANY_H2_RE.match(sub):
                break
            sub_m = re.match(r"^\s+[-*]\s+(.+)$", sub)
            if sub_m is None:
                break
            tok = sub_m.group(1).strip().strip("`'\"")
            if tok and tok.lower() not in ("none", "n/a"):
                raw_items.append(tok)
            idx += 1

    norm_keys: set[str] = set()
    resolved_paths: set[Path] = set()
    bases = (project_root, cwd, None)
    for item in raw_items:
        key = _normalize_rel_key(item)
        if key:
            norm_keys.add(key)
        resolved = _resolve_existing_path(item, home=home, bases=bases)
        if resolved is not None:
            resolved_paths.add(resolved)
    return norm_keys, resolved_paths


def _expand_braces(path_expr: str, *, limit: int = 20) -> list[str]:
    """Expand a single `{a,b}` brace group into at most `limit` path strings."""
    m = _BRACE_RE.match(path_expr)
    if m is None:
        return [path_expr]
    prefix, inner, suffix = m.group(1), m.group(2), m.group(3)
    parts = [p.strip() for p in inner.split(",") if p.strip()]
    if not parts:
        return [path_expr]
    return [f"{prefix}{p}{suffix}" for p in parts[:limit]]


def _extract_rc_path_tokens(item_part: str, instr_part: str) -> list[str]:
    """Extract candidate file/directory paths from one `## required-context` line."""
    raw_tokens: list[str] = []
    seen: set[str] = set()

    def _add(tok: str) -> None:
        cleaned = tok.strip().strip("`'\"()[]<>,;:")
        if not cleaned or _SKIP_GLOB_TOKEN_RE.match(cleaned):
            return
        for expanded in _expand_braces(cleaned):
            if expanded not in seen:
                seen.add(expanded)
                raw_tokens.append(expanded)

    # Backticked paths in item_part (and explicit paths inside parentheticals of instr_part)
    for span in _BACKTICK_RE.findall(item_part):
        if _PATH_TOKEN_RE.search(span):
            _add(span)
    for span in _BACKTICK_RE.findall(instr_part):
        if not _SKIP_GLOB_TOKEN_RE.match(span.strip()) and (
            "/" in span or "\\" in span or span.strip().lower().endswith(".md")
        ):
            _add(span)

    # Bare path tokens in item_part outside backticks
    without_bt = _BACKTICK_RE.sub(" ", item_part)
    for m in _PATH_TOKEN_RE.finditer(without_bt):
        _add(m.group(0))

    return raw_tokens


def _resolve_rc_targets(
    tokens: list[str],
    *,
    is_user_scope_line: bool,
    home: Path,
    project_root: Path | None,
    cwd: Path | None,
    max_remaining: int,
) -> list[Path]:
    """Resolve `required-context` path tokens (files, dirs, or `*.md` globs) safely."""
    out: list[Path] = []
    bases = (project_root, cwd, None)

    for tok in tokens:
        if len(out) >= max_remaining:
            break

        # Handle bare filenames on explicit `user-scope` lines (avoid colliding with repo root)
        if is_user_scope_line and "/" not in tok and "\\" not in tok and not tok.startswith("~"):
            lower = tok.lower()
            if lower == "claude.md":
                tok = "~/.claude/CLAUDE.md"
            elif lower == "gemini.md":
                tok = "~/.gemini/GEMINI.md"
            elif lower == "agents.md":
                tok = "~/.gemini/config/AGENTS.md"
            else:
                continue

        # Handle directory globs (`dir/*.md`, `dir/*`) or directory paths (`dir/`)
        only_md = False
        target_str = tok
        if target_str.endswith("/*.md") or target_str.endswith("\\*.md"):
            target_str = target_str[:-5]
            only_md = True
        elif target_str.endswith("/*") or target_str.endswith("\\*"):
            target_str = target_str[:-2]
        elif target_str.endswith("/") or target_str.endswith("\\"):
            only_md = True

        resolved = _resolve_existing_path(target_str, home=home, bases=bases)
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


def _is_modified_rule(
    resolved: Path,
    *,
    project_root: Path | None,
    mod_keys: set[str],
    mod_paths: set[Path],
) -> bool:
    if resolved in mod_paths:
        return True
    if project_root is not None:
        try:
            rel = resolved.relative_to(project_root).as_posix().lower()
            if rel in mod_keys:
                return True
        except ValueError:
            pass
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

    rel_project: str | None = None
    if project_root is not None:
        try:
            rel_project = resolved.relative_to(project_root).as_posix()
        except ValueError:
            rel_project = None
    rel_project_lower = rel_project.lower() if rel_project is not None else ""

    rel_home: str | None = None
    if home is not None:
        try:
            rel_home = resolved.relative_to(home).as_posix()
        except ValueError:
            rel_home = None
    rel_home_lower = rel_home.lower() if rel_home is not None else ""

    if h == "antigravity":
        if resolved.name.lower() == "aitools-bootstrap.md":
            return "aitools-bootstrap.md"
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

    brief_path = _locate_mission_brief(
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
        home=effective_home,
        project_root=resolved_project,
        cwd=cwd,
    )

    in_rc = False
    seen_files: set[Path] = set()
    stat_count = 0
    read_in_full_bytes = 0
    dup_labels: list[str] = []
    seen_dup_labels: set[str] = set()
    foreign_cursor_flagged = False
    non_cursor = is_non_cursor_harness(harness)

    for line in brief_text.splitlines():
        if _REQ_CONTEXT_HEADING_RE.match(line):
            in_rc = True
            continue
        if in_rc and _ANY_H2_RE.match(line):
            break
        if not in_rc or not line.strip():
            continue

        if non_cursor and not foreign_cursor_flagged and has_unnegated_foreign_cursor_agents(line):
            foreign_cursor_flagged = True

        stripped = _RC_PREFIX_RE.sub("", line).strip()
        dash_matches = list(_DASH_SPLIT_RE.finditer(stripped))
        if not dash_matches:
            continue
        last_dash = dash_matches[-1]
        item_part = stripped[: last_dash.start()].strip()
        instr_part = stripped[last_dash.end() :].strip()

        if _NON_FULL_READ_RE.search(instr_part) is not None:
            continue
        if _MANDATORY_FULL_READ_RE.search(instr_part) is None:
            continue

        tokens = _extract_rc_path_tokens(item_part, instr_part)
        if not tokens:
            continue

        remaining = MAX_BRIEF_STAT_CALLS - stat_count
        if remaining <= 0:
            continue

        targets = _resolve_rc_targets(
            tokens,
            is_user_scope_line=_USER_SCOPE_RE.search(item_part) is not None,
            home=effective_home,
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

    if not event.prompt and not _has_explicit_empty_prompt(event.raw):
        msg = f"{REMINDER}\n[delegation-guard] {tool}: no prompt in the input; duty elements not checked."
        telemetry = [
            {
                "type": "delegation",
                "src": "ddg",
                "d": {
                    "score": 0,
                    "total": DUTY_TOTAL,
                    "missing": "",
                    "mode": mode,
                    "tool": tool,
                    "checked": 0,
                },
            }
        ]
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

    all_notes = [*prompt_advisories, *brief_warnings]
    missing_csv = ",".join(res.missing)

    detail: dict[str, Any] = {
        "score": res.score,
        "total": res.total,
        "missing": missing_csv,
        "mode": mode,
        "tool": tool,
        "checked": 1,
    }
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
    "REMINDER",
    "audit_mission_brief",
    "evaluate",
]
