#!/usr/bin/env bash
# test-antigravity-plugin.sh -- isolated-HOME tests for shared/antigravity/,
# scripts/setup-user-antigravity.sh, aitools-lib.sh dynamic 3-state skill
# collision guard, and MDM build-deploy.sh extraction.
#
# Covers:
#   - shared/antigravity/plugin.json schema (valid JSON, kebab-case name=aitools,
#     description <= 160 chars, semver version, omits skills/mcpServers, agy plugin
#     validate --strict when agy is on PATH)
#   - shared/antigravity/rules/aitools-bootstrap.md (< 2048 B, trigger: always_on,
#     points to ~/.aitools/reference/tool-ops-antigravity.md, no /Users/ paths)
#   - Absence guard: ~/.gemini/config absent -> OK n/a (not installed), dir NOT created
#   - Fresh presence deploy + idempotent re-run (aitools excluded from self-collision,
#     config.json & mcp_config.json untouched byte-for-byte, no hooks.json)
#   - Dynamic 3-state enabled-plugin skill collision guard (explicit enabled=true,
#     omitted enabled default-true, omitted enabled + plugin.json disabled=true,
#     explicit enabled=false, plus stale copy cleanup & user-modified preservation)
#   - Version-lag informational notice (enabled chrome-devtools-plugin 1.14.0 vs 1.16.0)
#   - --dry-run preview without writes
#   - Isolated-HOME MDM build-deploy.sh pure extract + deploy-harness + setup-user-antigravity
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/antigravity/test-antigravity-plugin.ps1). Bash 3.2 compatible.
# Usage: bash tests/antigravity/test-antigravity-plugin.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/antigravity/test-antigravity-plugin.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/antigravity/test-antigravity-plugin.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 27' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-user-antigravity.sh"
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

stage_harness() { # home_dir
    local h="$1"
    mkdir -p "$h/.aitools/antigravity/rules" \
        "$h/.aitools/skills/chrome-devtools" \
        "$h/.aitools/skills/a11y-debugging/references" \
        "$h/.aitools/skills/chrome-devtools-aitools" \
        "$h/.aitools/skills/delegate" \
        "$h/.aitools/skills/scratch"
    cp "$ROOT/shared/antigravity/plugin.json" "$h/.aitools/antigravity/plugin.json"
    cp "$ROOT/shared/antigravity/rules/aitools-bootstrap.md" "$h/.aitools/antigravity/rules/aitools-bootstrap.md"
    printf '# chrome-devtools v1.16.0\n' > "$h/.aitools/skills/chrome-devtools/SKILL.md"
    printf '# a11y-debugging v1.16.0\n' > "$h/.aitools/skills/a11y-debugging/SKILL.md"
    printf '# snippets\n' > "$h/.aitools/skills/a11y-debugging/references/a11y-snippets.md"
    printf '# chrome-devtools-aitools addendum\n' > "$h/.aitools/skills/chrome-devtools-aitools/SKILL.md"
    printf '# delegate skill\n' > "$h/.aitools/skills/delegate/SKILL.md"
    printf '# scratch skill\n' > "$h/.aitools/skills/scratch/SKILL.md"
    printf '# aitools skills manifest v1\na11y-debugging\tshared\nchrome-devtools\tshared\nchrome-devtools-aitools\tshared\ndelegate\tshared\nscratch\tshared\n' \
        > "$h/.aitools/skills/.aitools-skills-manifest"
}

run_script() { # extra args...
    local script_path="$SCRIPT"
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
        HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$script_path" "$@" > "$C/out" 2>&1
    CASE_RC=$?
}

# =========================================================================
# 1. Payload schema & size validation
# =========================================================================
C=""
check "payload: shared/antigravity/plugin.json exists" "[ -f '$ROOT/shared/antigravity/plugin.json' ]"
check "payload: shared/antigravity/rules/aitools-bootstrap.md exists" "[ -f '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' ]"

check "payload: plugin.json schema valid (name, displayName, version, description<=160, omits skills/mcpServers)" \
    "node -e '
const fs = require(\"fs\");
const path = require(\"path\");
const root = process.argv[1];
const pj = JSON.parse(fs.readFileSync(path.join(root, \"shared/antigravity/plugin.json\"), \"utf8\"));
if (pj.name !== \"aitools\") process.exit(1);
if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(pj.name)) process.exit(2);
if (typeof pj.displayName !== \"string\" || !pj.displayName.trim()) process.exit(3);
if (typeof pj.version !== \"string\" || !/^\d+\.\d+\.\d+$/.test(pj.version)) process.exit(4);
const verFile = path.join(root, \"VERSION\");
if (fs.existsSync(verFile)) {
    const expected = fs.readFileSync(verFile, \"utf8\").trim().replace(/^v/, \"\");
    if (pj.version !== expected) process.exit(5);
}
if (typeof pj.description !== \"string\" || pj.description.length === 0 || pj.description.length > 160) process.exit(6);
if (!pj.author || !pj.repository || !pj.license) process.exit(7);
if (\"skills\" in pj || \"mcpServers\" in pj) process.exit(8);
' '$ROOT'"

if command -v agy >/dev/null 2>&1; then
    check "payload: agy plugin validate --strict passes" \
        "agy plugin validate '$ROOT/shared/antigravity' --strict >/dev/null 2>&1"
fi

check "payload: aitools-bootstrap.md < 2048 bytes" \
    "[ \"\$(wc -c < '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' | tr -d ' ')\" -lt 2048 ]"
check "payload: aitools-bootstrap.md starts with trigger: always_on frontmatter" \
    "perl -0777 -ne 'exit(/\A---\r?\ntrigger: always_on\r?\n---\r?\n/ ? 0 : 1)' '$ROOT/shared/antigravity/rules/aitools-bootstrap.md'"
check "payload: aitools-bootstrap.md references ~/.aitools/reference/tool-ops-antigravity.md" \
    "grep -F '~/.aitools/reference/tool-ops-antigravity.md' '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' >/dev/null"
check "payload: aitools-bootstrap.md has no hardcoded /Users/ path" \
    "! grep -F '/Users/' '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' >/dev/null"
check "payload: aitools-bootstrap.md gives explicit read-in-full and follow-instructions directives" \
    "grep -F 'Read IN FULL' '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' >/dev/null && grep -F 'Follow Every Loaded Instruction' '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' >/dev/null"

# =========================================================================
# 2. Absence guard: ~/.gemini/config does not exist
# =========================================================================
setup_case absence
stage_harness "$H"
run_script
check "absence: exit 0" "[ '$CASE_RC' = 0 ]"
check "absence: summary reports OK antigravity n/a (not installed)" \
    "grep -qxF 'OK|antigravity|n/a (not installed)' '$C/summary'"
check "absence: ~/.gemini/config was NOT created" "[ ! -e '$H/.gemini/config' ] && [ ! -e '$H/.gemini' ]"

# =========================================================================
# 3. Fresh presence deploy + idempotent re-run (no other plugins)
# =========================================================================
setup_case fresh
stage_harness "$H"
mkdir -p "$H/.gemini/config"
printf '{\n  "plugins": {},\n  "userSettings": { "theme": "dark" }\n}\n' > "$H/.gemini/config/config.json"
cp "$H/.gemini/config/config.json" "$C/config.json.orig"
printf '{\n  "mcpServers": { "custom": { "command": "echo" } }\n}\n' > "$H/.gemini/config/mcp_config.json"
cp "$H/.gemini/config/mcp_config.json" "$C/mcp_config.json.orig"

run_script
check "fresh: exit 0" "[ '$CASE_RC' = 0 ]"
check "fresh: plugin.json deployed" "cmp -s '$ROOT/shared/antigravity/plugin.json' '$H/.gemini/config/plugins/aitools/plugin.json'"
check "fresh: rules/aitools-bootstrap.md deployed" "cmp -s '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' '$H/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md'"
check "fresh: all skills deployed including chrome-devtools and chrome-devtools-aitools" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/a11y-debugging/references/a11y-snippets.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools-aitools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/delegate/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/scratch/SKILL.md' ]"
check "fresh: config.json untouched byte-for-byte" "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"
check "fresh: mcp_config.json untouched byte-for-byte" "cmp -s '$C/mcp_config.json.orig' '$H/.gemini/config/mcp_config.json'"
check "fresh: plugin hooks.json absent" "[ ! -e '$H/.gemini/config/plugins/aitools/hooks.json' ]"
check "fresh: summary has OK antigravity plugin and OK antigravity skills" \
    "grep -q '^OK|antigravity plugin|2 added$' '$C/summary' && grep -q '^OK|antigravity skills|' '$C/summary'"

# Re-run must be idempotent and MUST NOT treat aitools's own skills as collisions!
run_script
check "rerun: exit 0" "[ '$CASE_RC' = 0 ]"
check "rerun: plugin verified (2 verified)" "grep -qxF 'OK|antigravity plugin|2 verified' '$C/summary'"
check "rerun: skills verified (not self-skipped)" \
    "grep -q '^OK|antigravity skills|6 verified$' '$C/summary' && [ -f '$H/.gemini/config/plugins/aitools/skills/delegate/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools/SKILL.md' ]"
check "rerun: config.json still untouched byte-for-byte" "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"

# =========================================================================
# 4. Dynamic 3-state enabled-plugin collision guard
# =========================================================================

# 4a. Explicit enabled: true
setup_case guard-explicit-true
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/a11y-debugging"
printf '{"name":"chrome-devtools-plugin","version":"1.14.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"version":"1.14.0"}' > "$H/.gemini/config/plugins/chrome-devtools-plugin/installed_version.json"
printf '# marketplace chrome-devtools\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools/SKILL.md"
printf '# marketplace a11y\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/a11y-debugging/SKILL.md"
printf '{\n  "plugins": { "chrome-devtools-plugin": { "enabled": true } }\n}\n' > "$H/.gemini/config/config.json"
cp "$H/.gemini/config/config.json" "$C/config.json.orig"

run_script
check "guard-explicit-true: exit 0" "[ '$CASE_RC' = 0 ]"
check "guard-explicit-true: skips overlapping chrome-devtools and a11y-debugging" \
    "[ ! -e '$H/.gemini/config/plugins/aitools/skills/chrome-devtools' ] && [ ! -e '$H/.gemini/config/plugins/aitools/skills/a11y-debugging' ]"
check "guard-explicit-true: still deploys chrome-devtools-aitools, delegate, scratch" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools-aitools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/delegate/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/scratch/SKILL.md' ]"
check "guard-explicit-true: DETAIL rows report plugin ownership" \
    "grep -qxF 'DETAIL|antigravity skills|chrome-devtools: owned by plugin chrome-devtools-plugin' '$C/summary' && grep -qxF 'DETAIL|antigravity skills|a11y-debugging: owned by plugin chrome-devtools-plugin' '$C/summary'"
check "guard-explicit-true: config.json untouched byte-for-byte" "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"
check "guard-explicit-true: logs informational version-lag notice (1.14.0 vs 1.16.0)" \
    "grep -F 'chrome-devtools-plugin' '$C/logs/deploy.log' | grep -F 'v1.14.0' | grep -F 'v1.16.0' >/dev/null"
check "guard-explicit-true: version-lag notice produces zero warnings/errors" \
    "! grep -q '^WARN|' '$C/summary' && ! grep -q '^ERROR|' '$C/summary'"

# 4b. Omitted enabled key in config.json (defaults to enabled)
setup_case guard-omitted-enabled
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/a11y-debugging"
printf '{"name":"chrome-devtools-plugin","version":"1.16.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{\n  "plugins": { "chrome-devtools-plugin": { "installedFrom": { "marketplace": "official" } } }\n}\n' > "$H/.gemini/config/config.json"
cp "$H/.gemini/config/config.json" "$C/config.json.orig"

run_script
check "guard-omitted-enabled: exit 0" "[ '$CASE_RC' = 0 ]"
check "guard-omitted-enabled: skips overlapping skills when enabled key omitted" \
    "[ ! -e '$H/.gemini/config/plugins/aitools/skills/chrome-devtools' ] && [ ! -e '$H/.gemini/config/plugins/aitools/skills/a11y-debugging' ]"
check "guard-omitted-enabled: still deploys chrome-devtools-aitools and delegate" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools-aitools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/delegate/SKILL.md' ]"
check "guard-omitted-enabled: no version-lag notice when plugin is at 1.16.0" \
    "! grep -F 'update chrome-devtools-plugin' '$C/logs/deploy.log' >/dev/null"
check "guard-omitted-enabled: config.json untouched" "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"

# 4c. Omitted enabled key + plugin.json disabled: true (disabled)
setup_case guard-manifest-disabled
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"chrome-devtools-plugin","disabled":true,"version":"1.14.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins": {}}\n' > "$H/.gemini/config/config.json"

run_script
check "guard-manifest-disabled: exit 0" "[ '$CASE_RC' = 0 ]"
check "guard-manifest-disabled: deploys chrome-devtools when plugin.json sets disabled:true" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools-aitools/SKILL.md' ]"
check "guard-manifest-disabled: no version-lag notice for disabled plugin" \
    "! grep -F 'update chrome-devtools-plugin' '$C/logs/deploy.log' >/dev/null"

# 4d. Explicit enabled: false in config.json (disabled)
setup_case guard-explicit-false
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/a11y-debugging"
printf '{"name":"chrome-devtools-plugin","version":"1.14.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{\n  "plugins": { "chrome-devtools-plugin": { "enabled": false } }\n}\n' > "$H/.gemini/config/config.json"
cp "$H/.gemini/config/config.json" "$C/config.json.orig"

run_script
check "guard-explicit-false: exit 0" "[ '$CASE_RC' = 0 ]"
check "guard-explicit-false: deploys our v1.16.0 chrome-devtools and a11y-debugging when plugin disabled" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/a11y-debugging/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools-aitools/SKILL.md' ]"
check "guard-explicit-false: config.json untouched" "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"

# 4e. Stale copy cleanup when chrome-devtools-plugin is later enabled (+ user-modified preserved)
setup_case guard-stale-cleanup
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/a11y-debugging"
printf '{"name":"chrome-devtools-plugin"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":false}}}\n' > "$H/.gemini/config/config.json"
run_script
check "guard-stale-cleanup: initial run deployed chrome-devtools and a11y-debugging" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/chrome-devtools/SKILL.md' ] && [ -f '$H/.gemini/config/plugins/aitools/skills/a11y-debugging/SKILL.md' ]"

# User modifies a11y-debugging locally, leaves chrome-devtools untouched; then enables plugin
printf '# my custom a11y edit\n' > "$H/.gemini/config/plugins/aitools/skills/a11y-debugging/SKILL.md"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"
run_script
check "guard-stale-cleanup: second run exit 0" "[ '$CASE_RC' = 0 ]"
check "guard-stale-cleanup: untouched harness copy of chrome-devtools backed up and removed" \
    "[ ! -e '$H/.gemini/config/plugins/aitools/skills/chrome-devtools' ] && ls -d '$H/.gemini/config/plugins/aitools/skills.bak.'*'/chrome-devtools' >/dev/null 2>&1"
check "guard-stale-cleanup: user-modified a11y-debugging kept with warning" \
    "[ -f '$H/.gemini/config/plugins/aitools/skills/a11y-debugging/SKILL.md' ] && grep -q '^WARN|antigravity skills|Kept a11y-debugging:' '$C/summary'"

# =========================================================================
# 4f. plugin.json deploys read-only (MANAGED_NO_REVIEW=true): zero prompts,
#     removed keys dropped, backup kept, zero warnings (Incident #185)
# =========================================================================
setup_case plugin-json-readonly
stage_harness "$H"
mkdir -p "$H/.gemini/config"
run_script
printf '{"name":"aitools","version":"0.0.1","deprecated":true}\n' > "$H/.gemini/config/plugins/aitools/plugin.json"
: > "$C/logs/deploy.log"
PTY="$ROOT/tests/managed-files/pty-run.py"
if command -v python3 >/dev/null 2>&1 && [ -f "$PTY" ]; then
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
        HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        python3 "$PTY" --input 'a\n' --log "$C/out" -- "$TB" "$SCRIPT"
    CASE_RC=$?
else
    run_script
fi
check "plugin-json-readonly: exit 0, zero menus, source wins verbatim (deprecated key gone)" \
    "[ '$CASE_RC' = 0 ] && ! grep -q 'choice \[' '$C/out' && cmp -s '$ROOT/shared/antigravity/plugin.json' '$H/.gemini/config/plugins/aitools/plugin.json' && ! grep -q '\"deprecated\"' '$H/.gemini/config/plugins/aitools/plugin.json'"
check "plugin-json-readonly: backup kept, read-only logged, zero warnings" \
    "ls '$H/.gemini/config/plugins/aitools/'plugin.json.bak.* >/dev/null 2>&1 && grep -qF 'read-only copy: source wins, backup kept' '$C/logs/deploy.log' && ! grep -q '^WARN|' '$C/summary'"

# =========================================================================
# 5. --dry-run test
# =========================================================================
setup_case dryrun
stage_harness "$H"
mkdir -p "$H/.gemini/config"
run_script --dry-run
check "dryrun: exit 0" "[ '$CASE_RC' = 0 ]"
check "dryrun: plugins/aitools NOT created" "[ ! -e '$H/.gemini/config/plugins/aitools' ]"
check "dryrun: summary reports dry run for plugin and skills" \
    "grep -qxF 'OK|antigravity plugin|dry run (no files written)' '$C/summary' && grep -qxF 'OK|antigravity skills|dry run (no files written)' '$C/summary'"

# =========================================================================
# 6. Isolated-HOME MDM build-deploy.sh pure extract & end-to-end test
# =========================================================================
setup_case mdm
DOT="$C/aitools-testuser"
mkdir -p "$DOT/claude" "$H/.aitools"
printf '{"version":2,"identity":{"name":"Test","email":"t@example.invalid","github":"testuser","company":"test"},"cursor":{"cli":{"vimMode":false,"model":"auto"}},"profiles":{}}\n' \
    > "$DOT/profile.json"
printf '# Test\n' > "$DOT/claude/CLAUDE.md"
printf '{\n  "version": 3,\n  "reposPath": "%s",\n  "repoPath": "%s",\n  "userRepoPath": "%s"\n}\n' \
    "$C" "$ROOT" "$DOT" > "$H/.aitools/config.json"

env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN \
    HOME="$H" AITOOLS_USER_REPO_PATH="$DOT" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$ROOT/scripts/build-deploy.sh" > "$C/out" 2>&1
MDM_BUILD_RC=$?
check "mdm: build-deploy.sh exit 0" "[ '$MDM_BUILD_RC' = 0 ]"
check "mdm: deploy/setup-user-antigravity.sh and .ps1 generated" \
    "[ -x '$DOT/deploy/setup-user-antigravity.sh' ] && [ -f '$DOT/deploy/setup-user-antigravity.ps1' ]"
check "mdm: generated setup-user-antigravity.sh passes $TB -n and inlined aitools-lib.sh" \
    "'$TB' -n '$DOT/deploy/setup-user-antigravity.sh' && ! grep -q '^source .*aitools-lib\.sh' '$DOT/deploy/setup-user-antigravity.sh'"
if command -v pwsh >/dev/null 2>&1; then
    check "mdm: generated setup-user-antigravity.ps1 passes pwsh ParseFile" \
        "pwsh -NoProfile -Command '\$e = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile(\"$DOT/deploy/setup-user-antigravity.ps1\", [ref]\$null, [ref]\$e); if (\$e.Count -gt 0) { \$e; exit 1 }'"
fi

# Run generated MDM deploy-harness.sh + setup-user-antigravity.sh in a fresh endpoint HOME
MDM_H="$C/mdm-home"
mkdir -p "$MDM_H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" "$C/mdm-logs"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$MDM_H/.gemini/config/config.json"
: > "$C/mdm-summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    HOME="$MDM_H" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/deploy-harness.sh" --skip-config > "$C/mdm-dh.out" 2>&1
MDM_DH_RC=$?
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    HOME="$MDM_H" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/setup-user-antigravity.sh" > "$C/out" 2>&1
MDM_AG_RC=$?
check "mdm-e2e: deploy-harness.sh staged ~/.aitools/antigravity/" \
    "[ '$MDM_DH_RC' = 0 ] && [ -f '$MDM_H/.aitools/antigravity/plugin.json' ] && [ -f '$MDM_H/.aitools/antigravity/rules/aitools-bootstrap.md' ]"
check "mdm-e2e: setup-user-antigravity.sh exit 0 and deployed plugin + non-colliding skills" \
    "[ '$MDM_AG_RC' = 0 ] && [ -f '$MDM_H/.gemini/config/plugins/aitools/plugin.json' ] && [ -f '$MDM_H/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md' ] && [ -f '$MDM_H/.gemini/config/plugins/aitools/skills/chrome-devtools-aitools/SKILL.md' ] && [ ! -e '$MDM_H/.gemini/config/plugins/aitools/skills/chrome-devtools' ]"

printf '\n=== test-antigravity-plugin.sh: %d PASS, %d FAIL ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
