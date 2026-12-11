"""ait_hooks.lib.delegation_scorer -- eight-element /delegate v2.0 prompt scorer.

Intent:
    Purpose: Score a delegation prompt string against the eight `/delegate` v2.0
    duty elements (`identity`, `rules`, `skills`, `OL`, `conflict`,
    `WRITE_BLOCKED`, `access`, `md-prefix`) with exact regex and window-bound
    parity to `shared/hooks/delegation-duty-guard.sh` (and
    `workflow-delegation-guard.sh`), returning structured score, missing list,
    and per-element guidance.
    Scope: `DelegationScore`, `ALL_ELEMENTS`, `DUTY_TOTAL`, `DEFAULT_MAX_CHARS`,
    `ELEMENT_GUIDANCE`, and `score_delegation_prompt()`. NOT hook event
    filtering, telemetry emission, or wire formatting (`delegation_duty_guard.py`).
    Audience: `ait_hooks.hooks.delegation_duty_guard`, workflow delegation
    checks, and parity tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import re
from dataclasses import dataclass

DUTY_TOTAL = 8
DEFAULT_MAX_CHARS = 262144

ALL_ELEMENTS: tuple[str, ...] = (
    "identity",
    "rules",
    "skills",
    "OL",
    "conflict",
    "WRITE_BLOCKED",
    "access",
    "md-prefix",
)

ELEMENT_GUIDANCE: dict[str, str] = {
    "identity": (
        "Identity: give the delegate a name and role (e.g. 'You are S3-Alpha')."
    ),
    "rules": (
        "Rules and CLAUDE.md: tell the delegate to read in full every user- and "
        "project-scope CLAUDE.md and rule (~/.claude/CLAUDE.md, "
        "~/.claude/rules/*.md, <repo>/CLAUDE.md, <repo>/.claude/rules/*.md), "
        "by absolute path."
    ),
    "skills": (
        "Skills: tell the delegate to load /delegate first, before any delegate "
        "of its own, and to pass that on; then name the task skills."
    ),
    "OL": (
        "OL: include the operational learning relevant to the task, with sources."
    ),
    "conflict": (
        "Conflict priority (D-DEL6): commander's words newest first, then the "
        "prompt, then skills; report CONFLICT: lines."
    ),
    "WRITE_BLOCKED": (
        "WRITE_BLOCKED: on a denied write or tool call, output "
        "'WRITE_BLOCKED: <what> -- <denial text>' and do not route around it."
    ),
    "access": (
        "Access: give absolute paths to every file and directory, including "
        "the delegate's scratch dir."
    ),
    "md-prefix": (
        "Name prefix (D-DEL1): tell the delegate to start every .md file name "
        "with its name, e.g. 'S2-report.md'."
    ),
}

# 1. Identity (role name or case-sensitive mission name S1-S9)
_IDENTITY_PHRASE_RE = re.compile(r"you\s+are|your\s+identity|your\s+role", re.IGNORECASE)
_IDENTITY_MISSION_RE = re.compile(r"(?<![A-Za-z0-9])S[1-9](?![A-Za-z0-9])")

# 2. Rules AND CLAUDE.md files (both must match)
_RULES_CLAUDE_RE = re.compile(r"CLAUDE\.md", re.IGNORECASE)
_RULES_WORD_RE = re.compile(r"\brules?\b", re.IGNORECASE)

# 3. Skills, /delegate first
_SKILLS_RE = re.compile(r"/delegate\b|delegate\s+skill|skills[/\\]+delegate\b", re.IGNORECASE)

# 4. Operational learning
_OL_RE = re.compile(r"operational\s+learning|carry[\s-]+forward|OL-", re.IGNORECASE)

# 5. Conflict priority (D-DEL6)
_CONFLICT_EXACT_RE = re.compile(r"D-DEL6|CONFLICT:")
_CONFLICT_PHRASE_RE = re.compile(r"conflict\s+priority", re.IGNORECASE)

# 6. WRITE_BLOCKED signal (case-sensitive)
_WRITE_BLOCKED_RE = re.compile(r"WRITE_BLOCKED")

# 7. Access: explicit / absolute paths
_ACCESS_RE = re.compile(
    r"explicit\s+(?:absolute\s+)?paths"
    r"|absolute\s+paths?"
    r"|Glob/Grep"
    r"|cross-repo"
    r"|OL-O12"
    r"|(?<![\w.])(?:/Users/|/home/|/root/|/tmp/|~/)[\w.-]"
    r"|\b[A-Za-z]:[\\/][\w.-]",
    re.IGNORECASE,
)

# 8. Markdown name prefix (D-DEL1) with 200-hit bounded window search (PR #122 N2)
_MD_PATTERN = r"(?:\.md\b|markdown)"
_PFX_PATTERN = (
    r"(?:name.{0,60}?prefix"
    r"|prefix.{0,60}?name"
    r"|(?:start|begin)s?\s+with\s+(?:your|the)\s+(?:agent\s+)?name)"
)
_MD_RE = re.compile(_MD_PATTERN, re.IGNORECASE)
_MDP_WINDOW_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(rf"{_PFX_PATTERN}.{{0,160}}?{_MD_PATTERN}", re.IGNORECASE | re.DOTALL),
    re.compile(rf"{_MD_PATTERN}.{{0,160}}?{_PFX_PATTERN}", re.IGNORECASE | re.DOTALL),
    re.compile(rf"name.{{0,80}}?{_MD_PATTERN}.{{0,80}}?prefix", re.IGNORECASE | re.DOTALL),
    re.compile(rf"prefix.{{0,80}}?{_MD_PATTERN}.{{0,80}}?name", re.IGNORECASE | re.DOTALL),
)
_MAX_MD_WINDOWS = 200


@dataclass(frozen=True)
class DelegationScore:
    """Result of scoring one delegation prompt against the eight duty elements."""

    score: int
    total: int
    missing: list[str]
    guidance: str


def _has_md_prefix(text: str) -> bool:
    """Return True if text satisfies D-DEL1 markdown name-prefix criteria."""
    if "D-DEL1" in text:
        return True
    for hits, match in enumerate(_MD_RE.finditer(text)):
        if hits >= _MAX_MD_WINDOWS:
            break
        start = max(0, match.start() - 250)
        window = text[start : start + 500 + (match.end() - match.start())]
        if any(pat.search(window) is not None for pat in _MDP_WINDOW_PATTERNS):
            return True
    return False


def score_delegation_prompt(
    prompt: str,
    max_chars: int = DEFAULT_MAX_CHARS,
) -> DelegationScore:
    """Score `prompt` (capped to `max_chars`) for the eight /delegate v2.0 elements."""
    raw_text = prompt if isinstance(prompt, str) else ""
    text = raw_text[:max_chars] if max_chars > 0 else ""

    checks: tuple[tuple[str, bool], ...] = (
        (
            "identity",
            bool(_IDENTITY_PHRASE_RE.search(text) or _IDENTITY_MISSION_RE.search(text)),
        ),
        (
            "rules",
            bool(_RULES_CLAUDE_RE.search(text) and _RULES_WORD_RE.search(text)),
        ),
        ("skills", bool(_SKILLS_RE.search(text))),
        ("OL", bool(_OL_RE.search(text))),
        (
            "conflict",
            bool(_CONFLICT_EXACT_RE.search(text) or _CONFLICT_PHRASE_RE.search(text)),
        ),
        ("WRITE_BLOCKED", bool(_WRITE_BLOCKED_RE.search(text))),
        ("access", bool(_ACCESS_RE.search(text))),
        ("md-prefix", _has_md_prefix(text)),
    )

    score = 0
    missing: list[str] = []
    for name, passed in checks:
        if passed:
            score += 1
        else:
            missing.append(name)

    guidance = " ".join(ELEMENT_GUIDANCE[name] for name in missing)
    return DelegationScore(
        score=score,
        total=DUTY_TOTAL,
        missing=missing,
        guidance=guidance,
    )


__all__ = [
    "ALL_ELEMENTS",
    "DEFAULT_MAX_CHARS",
    "DUTY_TOTAL",
    "DelegationScore",
    "ELEMENT_GUIDANCE",
    "score_delegation_prompt",
]
