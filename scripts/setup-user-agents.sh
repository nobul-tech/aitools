#!/usr/bin/env bash
# setup-user-agents.sh -- Fan out shared skills to ~/.agents/skills/ (macOS/Linux)
# Safe to re-run -- checks each skill file and skips what is already up to date.
# Platform: macOS/Linux. On Windows, use setup-user-agents.ps1.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Fans out ~/.aitools/skills/* into ~/.agents/skills/ (universal user-scope
# skills hub natively auto-loaded by Antigravity App/CLI, Codex, OpenCode V2,
# Cursor IDE/CLI, and Grok Build 2.x; NOT Claude Code), presence-guarded via
# agents_skills_applicable (never creates ~/.agents/ when no consumer exists).
#
# Managed:
#   ~/.agents/skills/<name>/** (harness skills fanned out from ~/.aitools/skills)
# Preserved / untouched:
#   All user-created skill directories and symlinks under ~/.agents/skills/.
#   NEVER creates ~/.agents/rules/ or ~/.agents/AGENTS.md (0 of 5 harnesses read
#   them globally).
#
# Usage: setup-user-agents.sh [--dry-run] [--force] [--help]

# --- BEGIN agents body (extracted by build-deploy) ---
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-user-agents"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use ${SCRIPT_NAME}.ps1 instead."
        exit 1 ;;
esac

# --- Flag parsing ---
DRY_RUN=false
FORCE=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        --force)   FORCE=true ;;
        --help|-h)
            perl -ne 'next if $. == 1; last unless /^#/; next if /^# --- (?:BEGIN|END) /; s/^# ?//; print' "${BASH_SOURCE[0]}"
            exit 0 ;;
        *)
            write_error "agents skills" "bad arguments" "unknown option: $arg (see --help)"
            exit 1 ;;
    esac
done
[ "${AITOOLS_DRY_RUN:-}" = "1" ] && DRY_RUN=true
[ "${AITOOLS_FORCE:-}" = "1" ] && FORCE=true
if [ "$FORCE" = "true" ]; then export AITOOLS_FORCE=1; fi
[ "$DRY_RUN" = "true" ] && log "[DRY RUN] Preview mode -- no files will be written"

# --- Presence guard: never create ~/.agents/ when no consumer is installed ---
if ! agents_skills_applicable; then
    log "No ~/.agents/skills/ consumer directory found -- skipping (not installed)"
    write_summary OK "agents skills" "n/a (not installed)"
    exit 0
fi

REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ADOPT_REPO=""
if [ -e "$REPO_DIR/.git" ] && [ -d "$REPO_DIR/shared/skills" ]; then
    ADOPT_REPO="$REPO_DIR"
fi

HARNESS_SKILLS_DIR="$HOME/.aitools/skills"
AGENTS_SKILLS_DEST="$HOME/.agents/skills"

log "Step 1: Universal ~/.agents/skills/ fan-out ($(display_path "$AGENTS_SKILLS_DEST"))"

if [ ! -d "$HARNESS_SKILLS_DIR" ]; then
    log "No harness skills at $(display_path "$HARNESS_SKILLS_DIR") (deploy-harness has not run) -- skipping"
    write_summary OK "agents skills" "n/a (no harness skills)"
else
    fanout_harness_skills "agents skills" "$AGENTS_SKILLS_DEST" "$ADOPT_REPO" ""
fi
# --- END agents body (extracted by build-deploy) ---

# --- BEGIN exit (extracted by build-deploy) ---
if [ "$ERRORS" -gt 0 ]; then
    log "FAILED with $ERRORS error(s)" "error"
    exit 1
elif [ "$WARNINGS" -gt 0 ]; then
    log "COMPLETED with $WARNINGS warning(s)" "warn"
    exit 0
else
    log "COMPLETED successfully" "ok"
    exit 0
fi
# --- END exit (extracted by build-deploy) ---
