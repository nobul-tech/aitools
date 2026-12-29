"""ait_hooks.lib.delegation_scorer -- ten-element /delegate v3.8 prompt scorer.

Intent:
    Purpose: Score a delegation prompt string against the ten `/delegate` v3.8
    duty elements (`identity`, `rules`, `skills`, `OL`, `transcripts`,
    `conflict`, `WRITE_BLOCKED`, `md-prefix`, `brief`, `scratch`) with exact
    regex and window-bound parity to `shared/hooks/legacy/workflow-delegation-guard.sh`,
    plus pure non-blocking `#269`/`#270` advisories (`Skill overrides: none.`
    shipping contradictions with read-only audit negative-control gating,
    level >= 2 distinct ancestor transcript verification, and negation-aware
    foreign `.cursor/AGENTS.md` detection) and zero-path `#271` per-element
    guidance.
    Scope: `DelegationScore`, `ALL_ELEMENTS`, `DUTY_TOTAL`, `DEFAULT_MAX_CHARS`,
    `ELEMENT_GUIDANCE`, `is_non_cursor_harness()`,
    `has_unnegated_foreign_cursor_agents()`, and `score_delegation_prompt()`.
    NOT filesystem brief auditing, event filtering, or telemetry emission
    (`delegation_duty_guard.py`).
    Audience: `ait_hooks.hooks.delegation_duty_guard`, workflow delegation
    checks, and parity tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field

DUTY_TOTAL = 10
DEFAULT_MAX_CHARS = 262144

ALL_ELEMENTS: tuple[str, ...] = (
    "identity",
    "rules",
    "skills",
    "OL",
    "transcripts",
    "conflict",
    "WRITE_BLOCKED",
    "md-prefix",
    "brief",
    "scratch",
)

# #271: Concise, targeted, zero-path per-element guidance (no hardcoded file paths).
ELEMENT_GUIDANCE: dict[str, str] = {
    "identity": "Identity: name the delegate, role, level, and parallel scopes.",
    "rules": "Required context: point to the brief required-context RC IDs in execution order.",
    "skills": "Skills: require /delegate as RC001 and recursive pass-down.",
    "OL": "OL: include relevant operational learning with sources.",
    "transcripts": "Transcripts: include your transcript and every ancestor transcript path.",
    "conflict": "Conflict priority (D-DEL6): state the 4-tier conflict order and CONFLICT: reporting.",
    "WRITE_BLOCKED": "WRITE_BLOCKED: require immediate WRITE_BLOCKED reporting with no retry (D-DEL9).",
    "md-prefix": "Name prefix (D-DEL1): require prefixing created markdown files with the mission name.",
    "brief": "Mission brief (D-DEL10): give the brief path and verbatim objectives (D-DEL8).",
    "scratch": "Scratch: direct the delegate to follow /scratch.",
}

# 1. Identity (role phrase or case-sensitive mission code S1-S9)
_IDENTITY_PHRASE_RE = re.compile(r"you\s+are|your\s+identity|your\s+role", re.IGNORECASE)
_IDENTITY_MISSION_RE = re.compile(r"(?<![A-Za-z0-9])S[1-9](?![A-Za-z0-9])")

# 2. Required context: legacy (CLAUDE.md + rules) OR brief RC-ID delegation form (#270)
_RULES_CLAUDE_RE = re.compile(r"CLAUDE\.md", re.IGNORECASE)
_RULES_WORD_RE = re.compile(r"\brules?\b", re.IGNORECASE)
_RULES_RC_ID_RE = re.compile(r"\b[0-9a-f]{4}-RC\d{3}\b|\bRC001\b", re.IGNORECASE)
_RULES_RC_CTX_RE = re.compile(r"required[\s-]+context|scoped\s+rules|Always-on:", re.IGNORECASE)
_RULES_BRIEF_REF_RE = re.compile(r"-brief\.md\b|mission\s+brief", re.IGNORECASE)

# 3. Skills, /delegate first
_SKILLS_RE = re.compile(r"/delegate\b|delegate\s+skill|skills[/\\]+delegate\b", re.IGNORECASE)

# 4. Operational learning
_OL_RE = re.compile(r"operational\s+learning|carry[\s-]+forward|OL-", re.IGNORECASE)

# 5. Parent / ancestor transcripts
_TRANSCRIPTS_RE = re.compile(
    r"(?:parent|ancestor|chain-of-command|session)\s+transcripts?"
    r"|\btranscripts?\s*:"
    r"|transcript(?:_full)?\.jsonl"
    r"|read-session(?:-full)?\.py"
    r"|agent-transcripts[/\\]"
    r"|\.claude[/\\]projects[/\\][^\s\"'<>]+\.jsonl"
    r"|\.gemini[/\\]antigravity[/\\]brain[/\\][^\s\"'<>]+\.jsonl",
    re.IGNORECASE,
)

# 6. Conflict priority (D-DEL6)
_CONFLICT_EXACT_RE = re.compile(r"\bD-DEL6\b|CONFLICT:")
_CONFLICT_PHRASE_RE = re.compile(r"conflict\s+priority", re.IGNORECASE)

# 7. WRITE_BLOCKED signal (case-sensitive)
_WRITE_BLOCKED_RE = re.compile(r"WRITE_BLOCKED")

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
_D_DEL1_RE = re.compile(r"\bD-DEL1\b")

# 9. Mission brief (D-DEL10); single non-space char before -brief.md is O(N) equivalent to +
_BRIEF_PHRASE_RE = re.compile(r"mission\s+brief|[^\s\"'`<>]-brief\.md\b", re.IGNORECASE)
_BRIEF_EXACT_RE = re.compile(r"\bD-DEL10\b")

# 10. Scratch (/scratch)
_SCRATCH_RE = re.compile(
    r"/scratch\b"
    r"|\.scratch[/\\]"
    r"|scratch\s+(?:dir(?:ectory)?|folder|path)"
    r"|\bscratch\s*:",
    re.IGNORECASE,
)

# --- #269 Advisories: Skill overrides contradiction & level >= 2 ancestor transcripts ---
_SKILL_OVERRIDES_NONE_RE = re.compile(r"\bskill\s+overrides\s*:\s*none\b\.?", re.IGNORECASE)
_SHIPPING_REF_RE = re.compile(r"\bpr-ship\b|(?:references[/\\])?shipping\.md\b", re.IGNORECASE)
_HOLD_PAUSE_RE = re.compile(r"\bPAUSE\b")
_HOLD_NO_MERGE_RE = re.compile(
    r"\b(?:NEVER\s+merge|do\s+not\s+merge|no[\s-]merge)\b",
    re.IGNORECASE,
)
_HARD_READ_ONLY_PROHIBITION_RE = re.compile(
    r"\bNEVER\s+(?:modify|edit)\s+any\s+(?:tracked\s+)?files?\b"
    r"|\bout\s+of\s+scope\s*:[^\n]{0,120}\b(?:repo\s+)?(?:edits?|modif(?:y|ications?)|commits?)\b"
    r"|\bforbids?\s+repo\s+edits?\b",
    re.IGNORECASE,
)
_READ_ONLY_PHRASE_RE = re.compile(
    r"\bread[\s-]only\s+(?:audit|review|inspection|probe|mission)\b",
    re.IGNORECASE,
)
_DELEGATED_REVIEW_PREFIX_RE = re.compile(
    r"\b(?:run|launch|dispatch|invoke|spawn|start|trigger|request|commission|perform|delegate|get|obtain|pass)\s+"
    r"(?:an?\s+)?(?:(?:fresh|independent|separate|parallel|new|full)\s+){0,3}$",
    re.IGNORECASE,
)
_MISSION_ROLE_PREFIX_RE = re.compile(
    r"(?:^|(?:you\s+are|this\s+is|role|scope|intent|mission|mode|type)\s*[:(]?\s*(?:an?\s+)?|"
    r"strictly\s+|[-*#]+\s+|\(\s*)(?:(?:independent|strictly|fresh)\s+){0,2}$",
    re.IGNORECASE,
)
_META_DESCRIPTION_RE = re.compile(
    r"\b(?:flags?|detects?|contradict\w*|co-occurs?|negative[\s-]control|audit\s+description)\b",
    re.IGNORECASE,
)
_DOUBLE_QUOTED_RE = re.compile(r'"[^"\n]{0,300}"')
_SINGLE_QUOTED_RE = re.compile(r"'[^'\n]{0,300}'")
_BACKTICK_SPAN_RE = re.compile(r"`[^`\n]{0,300}`")

_IDENTITY_ANCHOR_RE = re.compile(
    r"you\s+are|##\s*(?:your\s+)?identity\b|delegated\s+by",
    re.IGNORECASE,
)
_LEVEL_PAREN_RE = re.compile(r"\(level\s+(\d+)\b", re.IGNORECASE)
_LEVEL_FIELD_RE = re.compile(r"(?:^|\n)\s*[-*]?\s*level\s*:\s*(\d+)\b", re.IGNORECASE)
_LEVEL_COMMA_RE = re.compile(r",\s*level\s+(\d+)\b", re.IGNORECASE)
_TRANSCRIPT_PATH_RE = re.compile(
    r"(?:~|%USERPROFILE%|[A-Za-z]:[\\/]|/)"
    r"[^\s\"'`<>()\[\],;]+\.jsonl\b",
    re.IGNORECASE,
)
_HOME_PREFIX_RE = re.compile(
    r"^(?:%USERPROFILE%/|[A-Za-z]:/Users/[^/]+/|/Users/[^/]+/|/home/[^/]+/|/root/)",
    re.IGNORECASE,
)
_AGY_BRAIN_RE = re.compile(r"\.gemini/antigravity/brain/([^/]+)/", re.IGNORECASE)
_NON_TRANSCRIPT_JSONL_BASENAMES: frozenset[str] = frozenset(
    {
        "events.jsonl",
        ".pending-context.jsonl",
        "checks.jsonl",
        "deploy.jsonl",
        "tool-ops-audit.jsonl",
    }
)
_PENDING_DRAIN_JSONL_RE = re.compile(r"^\.pending-context\.drain\.[^/]+\.jsonl$", re.IGNORECASE)
_TRANSCRIPT_SHAPED_PATH_RE = re.compile(
    r"(?:\.gemini/antigravity/brain/[^/]+/"
    r"|\.claude/projects/"
    r"|/agent-transcripts/"
    r"|\.grok/(?:agent-host|sessions)/"
    r"|\.codex/sessions/"
    r"|/(?:session-archives|transcripts?)/)",
    re.IGNORECASE,
)
_TRANSCRIPT_BASENAME_RE = re.compile(
    r"(?:transcript|session|agent-[^/]+).*\.jsonl$",
    re.IGNORECASE,
)

# --- #270 Negation-aware foreign .cursor/AGENTS.md detector ---
_CURSOR_HARNESSES = frozenset({"cursor", "grok-tui"})
_FOREIGN_CURSOR_AGENTS_RE = re.compile(r"\.cursor[/\\]AGENTS\.md\b", re.IGNORECASE)
_CLAUSE_BOUNDARY_RE = re.compile(r"(?:[.!?;]\s+|\n\s*(?:[-*#]|\d+\.|[0-9a-f]{4}-RC\d{3}:))", re.IGNORECASE)
_NEGATION_RE = re.compile(
    r"\b(?:do\s+not|don't|never|excluding|exclude|skip(?:ping)?|omit(?:ting)?|without|ignore|avoid|not)\b",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class DelegationScore:
    """Result of scoring one delegation prompt against the ten duty elements."""

    score: int
    total: int
    missing: list[str]
    guidance: str
    advisories: list[str] = field(default_factory=list)


def is_non_cursor_harness(harness: str) -> bool:
    """Return True iff `harness` identifies a concrete non-Cursor harness."""
    return bool(harness) and harness.strip().lower() not in _CURSOR_HARNESSES


def has_unnegated_foreign_cursor_agents(text: str) -> bool:
    """Return True if `text` references `.cursor/AGENTS.md` without a preceding negation."""
    for match in _FOREIGN_CURSOR_AGENTS_RE.finditer(text):
        window_start = max(0, match.start() - 140)
        prefix = text[window_start : match.start()]
        parts = _CLAUSE_BOUNDARY_RE.split(prefix)
        clause = parts[-1] if parts else prefix
        if _NEGATION_RE.search(clause) is None:
            return True
    return False


def _has_md_prefix(text: str) -> bool:
    """Return True if text satisfies D-DEL1 markdown name-prefix criteria."""
    if _D_DEL1_RE.search(text) is not None:
        return True
    for hits, match in enumerate(_MD_RE.finditer(text)):
        if hits >= _MAX_MD_WINDOWS:
            break
        start = max(0, match.start() - 250)
        window = text[start : start + 500 + (match.end() - match.start())]
        if any(pat.search(window) is not None for pat in _MDP_WINDOW_PATTERNS):
            return True
    return False


def _strip_fenced_and_blockquotes(text: str) -> list[str]:
    """Return non-fenced, non-blockquote lines from `text` in a single O(N) pass."""
    out: list[str] = []
    in_fence = False
    for line in text.splitlines():
        stripped = line.lstrip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence or stripped.startswith(">"):
            continue
        out.append(line)
    return out


def _is_read_only_mission(lines: list[str]) -> bool:
    """Return True iff the mission itself is declared read-only (not merely delegating a review)."""
    for line in lines:
        if _HARD_READ_ONLY_PROHIBITION_RE.search(line) is not None:
            return True
        for match in _READ_ONLY_PHRASE_RE.finditer(line):
            prefix = line[: match.start()]
            if _DELEGATED_REVIEW_PREFIX_RE.search(prefix) is not None:
                continue
            stripped_prefix = prefix.lstrip()
            if not stripped_prefix or _MISSION_ROLE_PREFIX_RE.search(stripped_prefix) is not None:
                return True
    return False


def _check_skill_overrides_contradiction(text: str) -> str | None:
    """#269: Detect operational shipping + PAUSE/no-merge contradicting `Skill overrides: none.`."""
    if _SKILL_OVERRIDES_NONE_RE.search(text) is None:
        return None

    lines = _strip_fenced_and_blockquotes(text)
    if _is_read_only_mission(lines):
        return None
    has_overrides_none = False
    has_shipping_ref = False
    has_hold_order = False

    for line in lines:
        no_quotes = _SINGLE_QUOTED_RE.sub(" ", _DOUBLE_QUOTED_RE.sub(" ", line))
        no_code = _BACKTICK_SPAN_RE.sub(" ", no_quotes)

        if not has_overrides_none and _SKILL_OVERRIDES_NONE_RE.search(no_code):
            has_overrides_none = True

        if not has_hold_order and (
            _HOLD_PAUSE_RE.search(no_code) or _HOLD_NO_MERGE_RE.search(no_code)
        ):
            if _META_DESCRIPTION_RE.search(no_code) is None:
                has_hold_order = True

        if not has_shipping_ref and _SHIPPING_REF_RE.search(no_quotes):
            if _META_DESCRIPTION_RE.search(no_code) is None:
                has_shipping_ref = True

        if has_overrides_none and has_shipping_ref and has_hold_order:
            return (
                "Skill overrides contradiction: prompt states 'Skill overrides: none.' "
                "alongside pr-ship/shipping.md and a PAUSE/no-merge order; declare the "
                "shipping override explicitly."
            )

    return None


def _extract_identity_level(text: str) -> int | None:
    """Extract numeric delegation level anchored near the Identity header."""
    for idx, anchor in enumerate(_IDENTITY_ANCHOR_RE.finditer(text)):
        if idx >= 5:
            break
        window = text[anchor.start() : anchor.start() + 250]
        for pat in (_LEVEL_PAREN_RE, _LEVEL_FIELD_RE, _LEVEL_COMMA_RE):
            m = pat.search(window)
            if m is not None:
                try:
                    return int(m.group(1))
                except ValueError:
                    return None
    return None


def _normalize_transcript_key(raw_path: str) -> str | None:
    """Normalize a transcript path across ~, home prefixes, slashes, and Antigravity full twins."""
    norm = raw_path.replace("\\", "/")
    if "..." in norm:
        return None
    while "//" in norm:
        norm = norm.replace("//", "/")
    norm = _HOME_PREFIX_RE.sub("~/", norm)

    basename = norm.rsplit("/", 1)[-1].lower()
    if basename in _NON_TRANSCRIPT_JSONL_BASENAMES or _PENDING_DRAIN_JSONL_RE.match(basename):
        return None

    norm_lower = norm.lower()
    if ("/.scratch/" in norm_lower or "/scratch/" in norm_lower) and "transcript" not in basename:
        return None

    agy_match = _AGY_BRAIN_RE.search(norm)
    if agy_match is not None:
        return f"antigravity-brain:{agy_match.group(1).lower()}"

    if (
        _TRANSCRIPT_SHAPED_PATH_RE.search(norm) is None
        and _TRANSCRIPT_BASENAME_RE.search(basename) is None
    ):
        return None
    return norm_lower


def _check_level_ancestor_transcripts(text: str) -> str | None:
    """#269: Require >= level distinct normalized ancestor transcript paths when level >= 2."""
    level = _extract_identity_level(text)
    if level is None or level < 2:
        return None

    distinct: set[str] = set()
    for match in _TRANSCRIPT_PATH_RE.finditer(text):
        key = _normalize_transcript_key(match.group(0))
        if key is not None:
            distinct.add(key)

    if len(distinct) < level:
        return (
            f"Level {level} launch lists {len(distinct)} distinct ancestor transcript path(s); "
            f"expected at least {level} (parent plus all ancestors)."
        )
    return None


def score_delegation_prompt(
    prompt: str,
    max_chars: int = DEFAULT_MAX_CHARS,
    *,
    harness: str = "",
) -> DelegationScore:
    """Score `prompt` (capped to `max_chars`) for the ten /delegate v3.8 elements and advisories."""
    raw_text = prompt if isinstance(prompt, str) else ""
    text = raw_text[:max_chars] if max_chars > 0 else ""

    has_rules = bool(
        (_RULES_CLAUDE_RE.search(text) and _RULES_WORD_RE.search(text))
        or (
            _RULES_RC_ID_RE.search(text)
            and _RULES_RC_CTX_RE.search(text)
            and _RULES_BRIEF_REF_RE.search(text)
        )
    )

    checks: tuple[tuple[str, bool], ...] = (
        (
            "identity",
            bool(_IDENTITY_PHRASE_RE.search(text) or _IDENTITY_MISSION_RE.search(text)),
        ),
        ("rules", has_rules),
        ("skills", bool(_SKILLS_RE.search(text))),
        ("OL", bool(_OL_RE.search(text))),
        ("transcripts", bool(_TRANSCRIPTS_RE.search(text))),
        (
            "conflict",
            bool(_CONFLICT_EXACT_RE.search(text) or _CONFLICT_PHRASE_RE.search(text)),
        ),
        ("WRITE_BLOCKED", bool(_WRITE_BLOCKED_RE.search(text))),
        ("md-prefix", _has_md_prefix(text)),
        (
            "brief",
            bool(_BRIEF_PHRASE_RE.search(text) or _BRIEF_EXACT_RE.search(text)),
        ),
        ("scratch", bool(_SCRATCH_RE.search(text))),
    )

    score = 0
    missing: list[str] = []
    for name, passed in checks:
        if passed:
            score += 1
        else:
            missing.append(name)

    advisories: list[str] = []
    override_adv = _check_skill_overrides_contradiction(text)
    if override_adv is not None:
        advisories.append(override_adv)
    level_adv = _check_level_ancestor_transcripts(text)
    if level_adv is not None:
        advisories.append(level_adv)
    if is_non_cursor_harness(harness) and has_unnegated_foreign_cursor_agents(text):
        advisories.append(
            f"Foreign-harness reference: .cursor/AGENTS.md is Cursor-specific and should not be loaded on {harness}."
        )

    guidance = " ".join(ELEMENT_GUIDANCE[name] for name in missing)
    return DelegationScore(
        score=score,
        total=DUTY_TOTAL,
        missing=missing,
        guidance=guidance,
        advisories=advisories,
    )


__all__ = [
    "ALL_ELEMENTS",
    "DEFAULT_MAX_CHARS",
    "DUTY_TOTAL",
    "DelegationScore",
    "ELEMENT_GUIDANCE",
    "has_unnegated_foreign_cursor_agents",
    "is_non_cursor_harness",
    "score_delegation_prompt",
]
