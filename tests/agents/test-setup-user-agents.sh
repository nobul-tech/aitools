#!/usr/bin/env bash
# test-setup-user-agents.sh -- isolated-HOME tests for scripts/setup-user-agents.sh
# and MDM build-deploy.sh pure extraction.
#
# Covers:
#   - --help (exit 0, usage shown, nothing created) and unknown option (exit 1, ERROR row)
#   - Absence guard: no consumer dir exists -> OK|agents skills|n/a (not installed), ~/.agents NOT created
#   - Presence triggers for all 6 consumers: ~/.gemini/config, ~/.cursor,
#     ${GROK_HOME:-~/.grok}, ${CODEX_HOME:-~/.codex}, ${OPENCODE_CONFIG_DIR:-~/.config/opencode},
#     and existing ~/.agents
#   - Full skill fan-out + idempotent rerun + STRICTLY ZERO ~/.agents/rules or ~/.agents/AGENTS.md
#   - Missing ~/.aitools/skills -> OK|agents skills|n/a (no harness skills), ~/.agents/skills NOT created
#   - Stale aitool-continue and tool-adopt retirement pruning via .aitools-skills-manifest
#   - User-created skill directory & symlink preservation
#   - --dry-run preview without writes
#   - Isolated-HOME MDM build-deploy.sh pure-extract smoke + end-to-end execution
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/agents/test-setup-user-agents.ps1). Bash 3.2 compatible.
# Usage: bash tests/agents/test-setup-user-agents.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/agents/test-setup-user-agents.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/agents/test-setup-user-agents.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 21' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-user-agents.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT

PASS=0
FAIL=0
C=""

check() { # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"
        FAIL=$((FAIL + 1))
        if [ -n "$C" ]; then
            if [ -f "$C/summary" ]; then
                printf '      | -- summary\n'
                perl -pe 's/\r//g; s/^/      | /' "$C/summary"
            fi
            if [ -f "$C/logs/deploy.log" ]; then
                printf '      | -- deploy.log (tail)\n'
                tail -n 20 "$C/logs/deploy.log" | perl -pe 's/^/      | /'
            fi
            if [ -f "$C/out" ]; then
                printf '      | -- out (tail)\n'
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 20
            fi
        fi
    fi
}

setup_case() { # name
    C="$TMP_ROOT/$1"
    H="$C/home"
    mkdir -p "$H" "$C/logs"
    : > "$C/summary"
}

stage_harness_skills() { # home_dir
    local h="$1"
    mkdir -p "$h/.aitools/skills/delegate/references" \
        "$h/.aitools/skills/scratch" \
        "$h/.aitools/skills/chrome-devtools"
    printf '# delegate skill\n' > "$h/.aitools/skills/delegate/SKILL.md"
    printf '# antigravity ref\n' > "$h/.aitools/skills/delegate/references/antigravity.md"
    printf '# scratch skill\n' > "$h/.aitools/skills/scratch/SKILL.md"
    printf '# chrome-devtools skill\n' > "$h/.aitools/skills/chrome-devtools/SKILL.md"
    printf '# aitools skills manifest v1\nchrome-devtools\tshared\ndelegate\tshared\nscratch\tshared\n' \
        > "$h/.aitools/skills/.aitools-skills-manifest"
}

run_script() { # extra args...
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
        -u GROK_HOME -u CODEX_HOME -u OPENCODE_CONFIG_DIR \
        HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    CASE_RC=$?
}

# =========================================================================
# 1. --help and bad argument
# =========================================================================
setup_case help-and-args
run_script --help
check "help: exit 0, usage shown, ~/.agents NOT created" \
    "[ '$CASE_RC' = 0 ] && grep -F 'Usage: setup-user-agents.sh' '$C/out' >/dev/null && [ ! -e '$H/.agents' ]"

run_script --bogus-flag
check "bad arg: exit 1 and ERROR row" \
    "[ '$CASE_RC' = 1 ] && grep -qxF 'ERROR|agents skills|bad arguments|unknown option: --bogus-flag (see --help)' '$C/summary'"

# =========================================================================
# 2. Absence guard: no consumer directory exists
# =========================================================================
setup_case absence
stage_harness_skills "$H"
run_script
check "absence: exit 0" "[ '$CASE_RC' = 0 ]"
check "absence: summary reports OK agents skills n/a (not installed)" \
    "grep -qxF 'OK|agents skills|n/a (not installed)' '$C/summary'"
check "absence: ~/.agents NOT created" "[ ! -e '$H/.agents' ]"

# =========================================================================
# 3. Presence triggers for each consumer directory
# =========================================================================
for consumer in gemini-config cursor grok codex opencode agents-dir; do
    setup_case "trigger-$consumer"
    stage_harness_skills "$H"
    case "$consumer" in
        gemini-config) mkdir -p "$H/.gemini/config" ;;
        cursor)        mkdir -p "$H/.cursor" ;;
        grok)          mkdir -p "$H/.grok" ;;
        codex)         mkdir -p "$H/.codex" ;;
        opencode)      mkdir -p "$H/.config/opencode" ;;
        agents-dir)    mkdir -p "$H/.agents" ;;
    esac
    run_script
    check "trigger ($consumer): exit 0, skills fanned out, zero rules/ or AGENTS.md" \
        "[ '$CASE_RC' = 0 ] && [ -f '$H/.agents/skills/delegate/SKILL.md' ] && [ -f '$H/.agents/skills/delegate/references/antigravity.md' ] && [ -f '$H/.agents/skills/scratch/SKILL.md' ] && [ -f '$H/.agents/skills/chrome-devtools/SKILL.md' ] && [ ! -e '$H/.agents/rules' ] && [ ! -e '$H/.agents/AGENTS.md' ]"
done

# Env-var override consumers (GROK_HOME, CODEX_HOME, OPENCODE_CONFIG_DIR)
setup_case trigger-env-codex
stage_harness_skills "$H"
mkdir -p "$C/custom-codex"
: > "$C/summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    -u GROK_HOME -u OPENCODE_CONFIG_DIR \
    CODEX_HOME="$C/custom-codex" \
    HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$SCRIPT" < /dev/null > "$C/out" 2>&1
CASE_RC=$?
check "trigger (CODEX_HOME override): exit 0 and fans out skills" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.agents/skills/delegate/SKILL.md' ] && [ ! -e '$H/.agents/rules' ] && [ ! -e '$H/.agents/AGENTS.md' ]"

# =========================================================================
# 4. Full fan-out, idempotent rerun, zero rules/ or AGENTS.md, missing harness skills
# =========================================================================
setup_case fanout-and-rerun
stage_harness_skills "$H"
mkdir -p "$H/.gemini/config"
run_script
check "fanout: exit 0 and 4 added summary row" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|agents skills|4 added' '$C/summary'"
check "fanout: strictly no ~/.agents/rules or ~/.agents/AGENTS.md" \
    "[ ! -e '$H/.agents/rules' ] && [ ! -e '$H/.agents/AGENTS.md' ]"

run_script
check "rerun: exit 0 and 4 verified" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|agents skills|4 verified' '$C/summary'"

setup_case missing-harness-skills
mkdir -p "$H/.gemini/config"
run_script
check "missing harness skills: exit 0, OK n/a (no harness skills), ~/.agents/skills NOT created" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|agents skills|n/a (no harness skills)' '$C/summary' && [ ! -e '$H/.agents/skills' ]"

# =========================================================================
# 5. Stale aitool-continue & tool-adopt retirement pruning via manifest
# =========================================================================
setup_case retire-stale
stage_harness_skills "$H"
mkdir -p "$H/.gemini/config" \
    "$H/.aitools/skills/aitool-continue.bak.2026-12-29T000000Z" \
    "$H/.aitools/skills/tool-adopt.bak.2026-12-29T000000Z" \
    "$H/.agents/skills/aitool-continue" \
    "$H/.agents/skills/tool-adopt"
printf '# retired aitool-continue\n' > "$H/.aitools/skills/aitool-continue.bak.2026-12-29T000000Z/SKILL.md"
printf '# retired tool-adopt\n' > "$H/.aitools/skills/tool-adopt.bak.2026-12-29T000000Z/SKILL.md"
printf '# retired aitool-continue\n' > "$H/.agents/skills/aitool-continue/SKILL.md"
printf '# retired tool-adopt\n' > "$H/.agents/skills/tool-adopt/SKILL.md"
printf '# aitools skills manifest v1\naitool-continue\tretired\nchrome-devtools\tshared\ndelegate\tshared\nscratch\tshared\ntool-adopt\tretired\n' \
    > "$H/.aitools/skills/.aitools-skills-manifest"

run_script
check "retire stale: exit 0, aitool-continue and tool-adopt backed up outside skills/ and removed" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.agents/skills/aitool-continue' ] && [ ! -e '$H/.agents/skills/tool-adopt' ] && ls -d '$H/.agents/skills.bak.'*'/aitool-continue' >/dev/null 2>&1 && ls -d '$H/.agents/skills.bak.'*'/tool-adopt' >/dev/null 2>&1"

# =========================================================================
# 6. User-created skill directory & symlink preservation
# =========================================================================
setup_case user-preserve
stage_harness_skills "$H"
mkdir -p "$H/.cursor" "$H/.agents/skills/my-custom-skill" "$C/external-skill"
printf '# my custom skill\n' > "$H/.agents/skills/my-custom-skill/SKILL.md"
printf '# linked skill\n' > "$C/external-skill/SKILL.md"
ln -s "$C/external-skill" "$H/.agents/skills/my-linked-skill"

run_script
check "user preserve: exit 0, custom skill and symlink preserved intact" \
    "[ '$CASE_RC' = 0 ] && grep -qxF '# my custom skill' '$H/.agents/skills/my-custom-skill/SKILL.md' && [ -L '$H/.agents/skills/my-linked-skill' ] && grep -qxF '# linked skill' '$H/.agents/skills/my-linked-skill/SKILL.md'"

# =========================================================================
# 7. --dry-run preview without writes
# =========================================================================
setup_case dryrun
stage_harness_skills "$H"
mkdir -p "$H/.gemini/config"
run_script --dry-run
check "dryrun: exit 0, ~/.agents NOT created, dry run summary row" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.agents' ] && grep -qxF 'OK|agents skills|dry run (no files written)' '$C/summary'"

# =========================================================================
# 8. Isolated-HOME MDM build-deploy.sh pure-extract smoke + e2e
# =========================================================================
setup_case mdm
DOT="$C/aitools-testuser"
mkdir -p "$DOT/claude" "$H/.aitools"
printf '{"version":2,"identity":{"name":"Test","email":"t@example.invalid","github":"testuser","company":"test"},"profiles":{}}\n' \
    > "$DOT/profile.json"
printf '# Test\n' > "$DOT/claude/CLAUDE.md"
printf '{\n  "version": 3,\n  "reposPath": "%s",\n  "repoPath": "%s",\n  "userRepoPath": "%s"\n}\n' \
    "$C" "$ROOT" "$DOT" > "$H/.aitools/config.json"

env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN \
    HOME="$H" AITOOLS_USER_REPO_PATH="$DOT" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$ROOT/scripts/build-deploy.sh" < /dev/null > "$C/out" 2>&1
MDM_BUILD_RC=$?
check "mdm: build-deploy.sh exit 0" "[ '$MDM_BUILD_RC' = 0 ]"
check "mdm: deploy/setup-user-agents.sh (+x) and .ps1 generated" \
    "[ -x '$DOT/deploy/setup-user-agents.sh' ] && [ -f '$DOT/deploy/setup-user-agents.ps1' ]"
check "mdm: generated setup-user-agents.sh passes $TB -n and inlined aitools-lib.sh" \
    "'$TB' -n '$DOT/deploy/setup-user-agents.sh' && ! grep -E '^source .*aitools-lib\.sh' '$DOT/deploy/setup-user-agents.sh' >/dev/null"
if command -v pwsh >/dev/null 2>&1; then
    check "mdm: generated setup-user-agents.ps1 passes pwsh ParseFile" \
        "pwsh -NoProfile -Command '\$e = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile(\"$DOT/deploy/setup-user-agents.ps1\", [ref]\$null, [ref]\$e); if (\$e.Count -gt 0) { \$e; exit 1 }'"
fi

MDM_H="$C/mdm-home"
mkdir -p "$MDM_H/.gemini/config" "$C/mdm-logs"
: > "$C/mdm-summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    -u GROK_HOME -u CODEX_HOME -u OPENCODE_CONFIG_DIR \
    HOME="$MDM_H" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/deploy-harness.sh" --skip-config < /dev/null > "$C/mdm-dh.out" 2>&1
MDM_DH_RC=$?
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    -u GROK_HOME -u CODEX_HOME -u OPENCODE_CONFIG_DIR \
    HOME="$MDM_H" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/setup-user-agents.sh" < /dev/null > "$C/out" 2>&1
MDM_AG_RC=$?
check "mdm-e2e: deploy-harness + setup-user-agents exit 0, skills deployed, zero rules/ or AGENTS.md" \
    "[ '$MDM_DH_RC' = 0 ] && [ '$MDM_AG_RC' = 0 ] && [ -f '$MDM_H/.agents/skills/delegate/SKILL.md' ] && [ ! -e '$MDM_H/.agents/rules' ] && [ ! -e '$MDM_H/.agents/AGENTS.md' ]"

printf '\n=== test-setup-user-agents.sh: %d PASS, %d FAIL ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
