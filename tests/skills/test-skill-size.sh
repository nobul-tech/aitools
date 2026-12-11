#!/usr/bin/env bash
# test-skill-size.sh -- guard every shared/skills/*/SKILL.md against exceeding
# the 20,000-byte progressive-disclosure budget (Claude Code compaction /
# Antigravity context budget).
#
# Grandfathered pre-split skills on current main are allowlisted with tight byte
# ceilings so they cannot silently grow; remove each exemption as its split PR
# lands (delegate is shrunk to <20,000 B by PR #216).
#
# Platform: macOS and Linux (POSIX-guarded). Bash 3.2 compatible.
# Usage: bash tests/skills/test-skill-size.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, skill size is checked by the macOS and Linux CI jobs.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, skill size is checked by the macOS and Linux CI jobs.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 12' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SKILLS_DIR="$ROOT/shared/skills"
MAX_BYTES=20000

# Grandfathered skills exceeding MAX_BYTES on current main (name -> ceiling).
# Remove each entry once its progressive-disclosure split merges:
#   - delegate: PR #216 splits delegate/SKILL.md to ~19,460 B (remove on merge!)
#   - aitool-continue: 26,020 B on main (pending split)
#   - handoff: 24,069 B on main (pending split)
skill_ceiling() {
    case "$1" in
        delegate)        printf '70000' ;;
        aitool-continue) printf '27000' ;;
        handoff)         printf '25000' ;;
        *)               printf '%s' "$MAX_BYTES" ;;
    esac
}

PASS=0
FAIL=0
COUNT=0

for skill_md in "$SKILLS_DIR"/*/SKILL.md; do
    [ -f "$skill_md" ] || continue
    COUNT=$((COUNT + 1))
    skill_name="$(basename "$(dirname "$skill_md")")"
    bytes="$(wc -c < "$skill_md" | tr -d ' ')"
    ceiling="$(skill_ceiling "$skill_name")"
    if [ "$bytes" -lt "$ceiling" ]; then
        if [ "$ceiling" -gt "$MAX_BYTES" ]; then
            printf 'PASS %s (%s B < grandfathered ceiling %s B)\n' "$skill_name" "$bytes" "$ceiling"
        else
            printf 'PASS %s (%s B < %s B)\n' "$skill_name" "$bytes" "$MAX_BYTES"
        fi
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s (%s B >= ceiling %s B) -- split detail into references/ to stay under %s B\n' \
            "$skill_name" "$bytes" "$ceiling" "$MAX_BYTES"
        FAIL=$((FAIL + 1))
    fi
done

if [ "$COUNT" -eq 0 ]; then
    printf 'FAIL no shared/skills/*/SKILL.md files found under %s\n' "$SKILLS_DIR"
    exit 1
fi

printf '\n=== test-skill-size.sh: %d PASS, %d FAIL (checked %d skills) ===\n' "$PASS" "$FAIL" "$COUNT"
[ "$FAIL" -eq 0 ]
