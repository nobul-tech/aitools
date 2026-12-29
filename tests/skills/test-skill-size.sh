#!/usr/bin/env bash
# test-skill-size.sh -- guard every shared/skills/*/SKILL.md against exceeding
# the 20,000-byte progressive-disclosure budget (Claude Code compaction /
# Antigravity context budget). Zero grandfathered exceptions.
#
# Intent:
#   Purpose: Enforce the strict < 20,000-byte size limit on every shared skill
#   SKILL.md with zero grandfathered exceptions.
#   Scope: Byte-size check for all shared/skills/*/SKILL.md files.
#   Audience: Developers, agents, and CI jobs validating shared skills.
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
    perl -ne 'print if $. >= 2 && $. <= 13' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SKILLS_DIR="$ROOT/shared/skills"
MAX_BYTES=20000

PASS=0
FAIL=0
COUNT=0

for skill_md in "$SKILLS_DIR"/*/SKILL.md; do
    [ -f "$skill_md" ] || continue
    COUNT=$((COUNT + 1))
    skill_name="$(basename "$(dirname "$skill_md")")"
    bytes="$(wc -c < "$skill_md" | tr -d ' ')"
    if [ "$bytes" -lt "$MAX_BYTES" ]; then
        printf 'PASS %s (%s B < %s B)\n' "$skill_name" "$bytes" "$MAX_BYTES"
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s (%s B >= %s B) -- split detail into references/ to stay under %s B\n' \
            "$skill_name" "$bytes" "$MAX_BYTES" "$MAX_BYTES"
        FAIL=$((FAIL + 1))
    fi
done

if [ "$COUNT" -eq 0 ]; then
    printf 'FAIL no shared/skills/*/SKILL.md files found under %s\n' "$SKILLS_DIR"
    exit 1
fi

printf '\n=== test-skill-size.sh: %d PASS, %d FAIL (checked %d skills) ===\n' "$PASS" "$FAIL" "$COUNT"
[ "$FAIL" -eq 0 ]
