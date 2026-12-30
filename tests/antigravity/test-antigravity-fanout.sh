#!/usr/bin/env bash
# test-antigravity-fanout.sh -- isolated-HOME tests for Option AGY-Direct
# native Antigravity fan-out (scripts/setup-user-antigravity.sh), retirement
# of shared/antigravity/*, anchored skills.json "exclude" 3-state guard,
# POSIX python3 fallback, and MDM build-deploy.sh pure extraction.
#
# Covers:
#   - Retirement proof: shared/antigravity/{plugin.json,rules/aitools-bootstrap.md} absent
#   - Absence guard: ~/.gemini/config absent -> OK|antigravity|n/a (not installed), dir NOT created
#   - Legacy ~/.gemini/config/plugins/aitools/ cleanup (identifiable via plugin.json name=aitools
#     or rules/aitools-bootstrap.md -> backed up OUTSIDE plugins/ to ~/.aitools/backups/ and removed;
#     unrecognized dir preserved with WARN + ACTION)
#   - ~/.gemini/config/AGENTS.md deploy from ~/.aitools/instructions/USER.md (no frontmatter,
#     missing USER.md -> OK n/a, >= 24,000 B rejected with ERROR)
#   - ~/.gemini/config/rules/*.md fan-out (trigger: always_on, >= 24,000 B rejected, retired-rule
#     backup OUTSIDE rules/ to ~/.aitools/backups/antigravity-rules/, user-authored retired rule kept
#     with WARN + ACTION, unmanaged user rules preserved, > 60,000 B aggregate budget WARN)
#   - Version-lag informational notice (enabled lagging plugin logs info, zero WARN/ERROR)
#   - ~/.gemini/config/skills.json "exclude" 3-state collision guard (anchored "/.agents/skills/<name>",
#     omits "entries" by default, enabled=true, omitted default-true, disabled=true, enabled=false ->
#     adds/removes managed entries while preserving user entries/inherits/custom excludes, corrupt JSON
#     refusal vs --force backup+rewrite, config.json & mcp_config.json untouched byte-for-byte)
#   - POSIX python3 fallback with node hidden from PATH
#   - --dry-run preview without writes
#   - Isolated-HOME MDM build-deploy.sh pure extract + deploy-harness + setup-user-antigravity e2e
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/antigravity/test-antigravity-fanout.ps1). Bash 3.2 compatible.
# Usage: bash tests/antigravity/test-antigravity-fanout.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/antigravity/test-antigravity-fanout.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/antigravity/test-antigravity-fanout.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 29' "$0"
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
                tail -n 25 "$C/logs/deploy.log" | perl -pe 's/^/      | /'
            fi
            if [ -f "$C/out" ]; then
                printf '      | -- out (tail)\n'
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 25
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
    mkdir -p "$h/.aitools/instructions" \
        "$h/.aitools/rules" \
        "$h/.aitools/skills/chrome-devtools" \
        "$h/.aitools/skills/a11y-debugging" \
        "$h/.aitools/skills/chrome-devtools-aitools" \
        "$h/.aitools/skills/delegate" \
        "$h/.aitools/skills/scratch"
    printf '# User Preferences\n\nFollow standing orders.\n\n## Machine-Specific\n\n- Machine: test\n' \
        > "$h/.aitools/instructions/USER.md"
    printf '# Delegation\n\nAlways load /delegate.\n' > "$h/.aitools/rules/delegation.md"
    printf '# Scratch\n\nPut temp files in session scratch.\n' > "$h/.aitools/rules/scratch.md"
    printf '# aitools rules manifest v1\ndelegation.md\tshared\nscratch.md\tshared\n' \
        > "$h/.aitools/rules/.aitools-rules-manifest"
    printf '# chrome-devtools v1.16.0\n' > "$h/.aitools/skills/chrome-devtools/SKILL.md"
    printf '# a11y-debugging v1.16.0\n' > "$h/.aitools/skills/a11y-debugging/SKILL.md"
    printf '# chrome-devtools-aitools addendum\n' > "$h/.aitools/skills/chrome-devtools-aitools/SKILL.md"
    printf '# delegate skill\n' > "$h/.aitools/skills/delegate/SKILL.md"
    printf '# scratch skill\n' > "$h/.aitools/skills/scratch/SKILL.md"
    printf '# aitools skills manifest v1\na11y-debugging\tshared\nchrome-devtools\tshared\nchrome-devtools-aitools\tshared\ndelegate\tshared\nscratch\tshared\n' \
        > "$h/.aitools/skills/.aitools-skills-manifest"
}

run_script() { # extra args...
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
        HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    CASE_RC=$?
}

# =========================================================================
# 1. Retirement proof: shared/antigravity/* retired 100% (Option AGY-Direct)
# =========================================================================
C=""
check "retired: shared/antigravity/plugin.json removed" "[ ! -e '$ROOT/shared/antigravity/plugin.json' ]"
check "retired: shared/antigravity/rules/aitools-bootstrap.md removed" "[ ! -e '$ROOT/shared/antigravity/rules/aitools-bootstrap.md' ]"

# =========================================================================
# 2. Absence guard: ~/.gemini/config does not exist
# =========================================================================
setup_case absence
stage_harness "$H"
run_script
check "absence: exit 0" "[ '$CASE_RC' = 0 ]"
check "absence: summary reports OK antigravity n/a (not installed)" \
    "grep -qxF 'OK|antigravity|n/a (not installed)' '$C/summary'"
check "absence: ~/.gemini/config NOT created" "[ ! -e '$H/.gemini/config' ] && [ ! -e '$H/.gemini' ]"

# =========================================================================
# 3. Legacy ~/.gemini/config/plugins/aitools/ cleanup
# =========================================================================
setup_case legacy-plugin-cleanup
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/aitools/rules" "$H/.gemini/config/plugins/aitools/skills/delegate"
printf '{"name":"aitools","version":"0.100.0"}\n' > "$H/.gemini/config/plugins/aitools/plugin.json"
printf -- '---\ntrigger: always_on\n---\nold bootstrap\n' > "$H/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md"
printf '# old skill\n' > "$H/.gemini/config/plugins/aitools/skills/delegate/SKILL.md"

run_script
check "legacy cleanup (plugin.json name=aitools): exit 0, plugins/aitools removed" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.gemini/config/plugins/aitools' ]"
check "legacy cleanup: backed up OUTSIDE plugins/ under ~/.aitools/backups/" \
    "ls -d '$H/.aitools/backups/antigravity-plugin-aitools.bak.'*'/plugin.json' >/dev/null 2>&1 && ! ls -d '$H/.gemini/config/plugins/'*bak* >/dev/null 2>&1"

# Also identifiable via rules/aitools-bootstrap.md alone (even if plugin.json missing)
setup_case legacy-plugin-bootstrap-only
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/aitools/rules"
printf -- '---\ntrigger: always_on\n---\nold bootstrap\n' > "$H/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md"
run_script
check "legacy cleanup (bootstrap file only): exit 0, removed and backed up outside plugins/" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.gemini/config/plugins/aitools' ] && ls -d '$H/.aitools/backups/antigravity-plugin-aitools.bak.'*'/rules/aitools-bootstrap.md' >/dev/null 2>&1"

# Unrecognized directory at plugins/aitools -> preserved with WARN + ACTION
setup_case legacy-plugin-unrecognized
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/aitools"
printf '{"name":"custom-user-plugin"}\n' > "$H/.gemini/config/plugins/aitools/plugin.json"
run_script
check "legacy cleanup (unrecognized): exit 0, preserved intact with WARN and ACTION" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.gemini/config/plugins/aitools/plugin.json' ] && grep -E '^WARN\|antigravity\|' '$C/summary' >/dev/null && grep -E '^ACTION\|' '$C/summary' >/dev/null"

# =========================================================================
# 4. Fresh native deploy (AGENTS.md + rules/*.md + no skills.json when 0 collisions) + rerun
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
check "fresh: ~/.gemini/config/AGENTS.md deployed verbatim (no frontmatter)" \
    "cmp -s '$H/.aitools/instructions/USER.md' '$H/.gemini/config/AGENTS.md' && ! head -n 1 '$H/.gemini/config/AGENTS.md' | grep -Fx -- '---' >/dev/null"
check "fresh: rules/*.md deployed with trigger: always_on and fanout marker" \
    "[ -f '$H/.gemini/config/rules/delegation.md' ] && [ -f '$H/.gemini/config/rules/scratch.md' ] && perl -0777 -ne 'exit(/\A---\ntrigger: always_on\n---\n<!-- aitools-fanout: generated by setup-user-antigravity from ~\/\.aitools\/rules\/delegation\.md; edit that rule, not this file -->\n/ ? 0 : 1)' '$H/.gemini/config/rules/delegation.md'"
check "fresh: no plugins/aitools created and no standalone ~/.gemini/AGENTS.md duplicate" \
    "[ ! -e '$H/.gemini/config/plugins/aitools' ] && [ ! -e '$H/.gemini/AGENTS.md' ]"
check "fresh: skills.json stays absent when zero collisions" \
    "[ ! -e '$H/.gemini/config/skills.json' ] && grep -qxF 'OK|antigravity skills|verified (no collisions)' '$C/summary'"
check "fresh: config.json & mcp_config.json untouched byte-for-byte" \
    "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json' && cmp -s '$C/mcp_config.json.orig' '$H/.gemini/config/mcp_config.json'"
check "fresh: summary has OK rows for antigravity agents, rules, skills" \
    "grep -qxF 'OK|antigravity agents|1 added' '$C/summary' && grep -qxF 'OK|antigravity rules|2 added' '$C/summary' && grep -qxF 'OK|antigravity skills|verified (no collisions)' '$C/summary'"

run_script
check "rerun: exit 0, agents verified, rules verified, skills verified, config.json untouched" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|antigravity agents|1 verified' '$C/summary' && grep -qxF 'OK|antigravity rules|2 verified' '$C/summary' && grep -qxF 'OK|antigravity skills|verified (no collisions)' '$C/summary' && cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"

# Missing staged USER.md -> OK n/a (no staged instructions)
setup_case missing-user-md
stage_harness "$H"
rm -f "$H/.aitools/instructions/USER.md"
mkdir -p "$H/.gemini/config"
run_script
check "missing USER.md: exit 0, OK antigravity agents n/a (no staged instructions), AGENTS.md absent" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|antigravity agents|n/a (no staged instructions)' '$C/summary' && [ ! -e '$H/.gemini/config/AGENTS.md' ]"

# Oversized USER.md (>= 24,000 B) -> rejected with ERROR
setup_case oversized-agents-md
stage_harness "$H"
perl -e 'print "# Big\n" . ("a" x 24050) . "\n"' > "$H/.aitools/instructions/USER.md"
mkdir -p "$H/.gemini/config"
run_script
check "oversized AGENTS.md: exit 1, ERROR antigravity agents mentioning 24,000, AGENTS.md NOT written" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|antigravity agents\|.*24,000' '$C/summary' >/dev/null && [ ! -e '$H/.gemini/config/AGENTS.md' ]"

# Leading YAML frontmatter in USER.md -> rejected with ERROR and does NOT deploy malformed AGENTS.md
setup_case frontmatter-agents-md
stage_harness "$H"
printf -- '---\ntitle: invalid\n---\n# User Preferences\n' > "$H/.aitools/instructions/USER.md"
mkdir -p "$H/.gemini/config"
run_script
check "frontmatter AGENTS.md (fresh): exit 1, ERROR rejecting YAML frontmatter, AGENTS.md NOT created" \
    "[ '$CASE_RC' = 1 ] && grep -qxF 'ERROR|antigravity agents|validation failed: AGENTS.md|YAML frontmatter is not allowed in AGENTS.md' '$C/summary' && [ ! -e '$H/.gemini/config/AGENTS.md' ]"

# Existing valid AGENTS.md is preserved untouched when USER.md gains leading YAML frontmatter (even with UTF-8 BOM + CRLF)
setup_case frontmatter-agents-md-existing
stage_harness "$H"
mkdir -p "$H/.gemini/config"
run_script
cp "$H/.gemini/config/AGENTS.md" "$C/agents.valid.orig"
perl -e 'binmode STDOUT, ":raw"; print "\xEF\xBB\xBF---\r\ntitle: bad\r\n---\r\n# Bad\r\n"' > "$H/.aitools/instructions/USER.md"
run_script
check "frontmatter AGENTS.md (existing): exit 1, ERROR rejecting YAML frontmatter, existing AGENTS.md untouched" \
    "[ '$CASE_RC' = 1 ] && grep -qxF 'ERROR|antigravity agents|validation failed: AGENTS.md|YAML frontmatter is not allowed in AGENTS.md' '$C/summary' && cmp -s '$C/agents.valid.orig' '$H/.gemini/config/AGENTS.md'"

# Mid-document horizontal rule --- in USER.md is NOT frontmatter -> deploys cleanly
setup_case horizontal-rule-agents-md
stage_harness "$H"
printf '# User Preferences\n\n---\n\nSection two.\n' > "$H/.aitools/instructions/USER.md"
mkdir -p "$H/.gemini/config"
run_script
check "horizontal-rule AGENTS.md: exit 0, mid-doc --- allowed and deployed verbatim" \
    "[ '$CASE_RC' = 0 ] && cmp -s '$H/.aitools/instructions/USER.md' '$H/.gemini/config/AGENTS.md'"

# =========================================================================
# 5. Rules fan-out edge cases: >= 24,000 B cap, retired-rule backup outside rules/,
#    unmanaged user rule preservation, > 60,000 B aggregate budget warning
# =========================================================================
setup_case rules-retire-and-preserve
stage_harness "$H"
mkdir -p "$H/.gemini/config/rules"
run_script
# Plant unmanaged user rule + user-authored rule matching a retired name
printf -- '---\ntrigger: always_on\n---\n# My personal rule\n' > "$H/.gemini/config/rules/my-user-rule.md"
printf -- '---\ntrigger: always_on\n---\n# My own hand-written tool-eval\n' > "$H/.gemini/config/rules/tool-eval.md"
# Retire scratch.md (was fanned out above) and tool-eval.md (NOT fanned out)
rm -f "$H/.aitools/rules/scratch.md"
printf '# aitools rules manifest v1\ndelegation.md\tshared\nscratch.md\tretired\ntool-eval.md\tretired\n' \
    > "$H/.aitools/rules/.aitools-rules-manifest"
run_script
check "retired fanout rule: scratch.md removed from rules/ and backed up OUTSIDE rules/ to ~/.aitools/backups/antigravity-rules/" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.gemini/config/rules/scratch.md' ] && ls '$H/.aitools/backups/antigravity-rules/scratch.md.bak.'* >/dev/null 2>&1 && ! ls '$H/.gemini/config/rules/'scratch.md.bak.* >/dev/null 2>&1"
check "retired non-fanout rule: tool-eval.md preserved with WARN and ACTION" \
    "[ -f '$H/.gemini/config/rules/tool-eval.md' ] && grep -E '^WARN\|antigravity rules\|kept tool-eval\.md:' '$C/summary' >/dev/null && grep -E '^ACTION\|' '$C/summary' >/dev/null"
check "unmanaged user rule: my-user-rule.md preserved untouched" \
    "grep -Fx '# My personal rule' '$H/.gemini/config/rules/my-user-rule.md' >/dev/null"

setup_case rules-oversized-and-budget
stage_harness "$H"
mkdir -p "$H/.gemini/config"
# Single oversized rule (>= 24,000 B)
perl -e 'print "# Too Big\n" . ("x" x 24000) . "\n"' > "$H/.aitools/rules/too-big.md"
# Three valid ~21,500 B rules => aggregate > 60,000 B
perl -e 'print "# R1\n" . ("a" x 21500) . "\n"' > "$H/.aitools/rules/r1.md"
perl -e 'print "# R2\n" . ("b" x 21500) . "\n"' > "$H/.aitools/rules/r2.md"
perl -e 'print "# R3\n" . ("c" x 21500) . "\n"' > "$H/.aitools/rules/r3.md"
printf '# aitools rules manifest v1\ndelegation.md\tshared\nr1.md\tshared\nr2.md\tshared\nr3.md\tshared\nscratch.md\tshared\ntoo-big.md\tshared\n' \
    > "$H/.aitools/rules/.aitools-rules-manifest"
run_script
check "oversized rule: exit 1, ERROR for too-big.md, too-big.md NOT written" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|antigravity rules\|failed: too-big\.md\|.*24,000' '$C/summary' >/dev/null && [ ! -e '$H/.gemini/config/rules/too-big.md' ]"
check "aggregate budget > 60,000 B: emits WARN antigravity rules exceeding 60,000-byte threshold" \
    "grep -E '^WARN\|antigravity rules\|aggregate Antigravity rules size .* exceeds 60,000-byte' '$C/summary' >/dev/null"

# =========================================================================
# 6. skills.json "exclude" 3-state collision guard (anchored /.agents/skills/<name>)
# =========================================================================
# 6a. Explicit enabled: true + version-lag notice + omits entries
setup_case skills-explicit-true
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
check "skills-explicit-true: exit 0" "[ '$CASE_RC' = 0 ]"
check "skills-explicit-true: skills.json writes anchored /.agents/skills/<name> excludes and omits entries" \
    "python3 -c '
import json, sys
with open(sys.argv[1], \"r\", encoding=\"utf-8\") as f:
    d = json.load(f)
assert isinstance(d, dict)
assert \"entries\" not in d, f\"unexpected entries key: {d}\"
assert d.get(\"exclude\") == [\"/.agents/skills/a11y-debugging\", \"/.agents/skills/chrome-devtools\"], f\"bad exclude: {d}\"
' '$H/.gemini/config/skills.json'"
check "skills-explicit-true: config.json untouched byte-for-byte" \
    "cmp -s '$C/config.json.orig' '$H/.gemini/config/config.json'"
check "skills-explicit-true: logs informational version-lag notice (v1.14.0 vs v1.16.0) with zero WARN/ERROR" \
    "grep -F 'chrome-devtools-plugin' '$C/logs/deploy.log' | grep -F 'v1.14.0' | grep -F 'v1.16.0' >/dev/null && ! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null"

# Idempotent rerun must not rewrite or create a new backup
run_script
check "skills-explicit-true rerun: exit 0, verified, no skills.json.bak.* created" \
    "[ '$CASE_RC' = 0 ] && ! ls '$H/.gemini/config/'skills.json.bak.* >/dev/null 2>&1"

# 6b. Omitted enabled key (defaults to enabled)
setup_case skills-omitted-enabled
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"chrome-devtools-plugin","version":"1.16.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins":{"chrome-devtools-plugin":{"installedFrom":{"marketplace":"official"}}}}\n' > "$H/.gemini/config/config.json"
run_script
check "skills-omitted-enabled: exit 0 and excludes /.agents/skills/chrome-devtools" \
    "[ '$CASE_RC' = 0 ] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"exclude\"] == [\"/.agents/skills/chrome-devtools\"]' '$H/.gemini/config/skills.json'"

# 6c. Omitted enabled + plugin.json disabled: true -> does NOT exclude
setup_case skills-manifest-disabled
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"chrome-devtools-plugin","disabled":true,"version":"1.14.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins":{}}\n' > "$H/.gemini/config/config.json"
run_script
check "skills-manifest-disabled: exit 0, skills.json stays absent (no collisions)" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.gemini/config/skills.json' ] && grep -qxF 'OK|antigravity skills|verified (no collisions)' '$C/summary'"

# 6d. Explicit enabled: false after prior enabled: true -> removes managed exclude,
#     preserves user entries, inherits, custom keys, and custom exclude items!
setup_case skills-disable-preserves-user
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/a11y-debugging"
printf '{"name":"chrome-devtools-plugin"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"
printf '{\n  "inherits": true,\n  "entries": [{"path": "~/my-skills"}],\n  "customKey": 42,\n  "exclude": ["/.agents/skills/my-private-skill", "custom-glob"]\n}\n' \
    > "$H/.gemini/config/skills.json"
run_script
check "skills-merge (enabled): preserves user keys/entries/excludes AND appends anchored plugin excludes" \
    "[ '$CASE_RC' = 0 ] && ls '$H/.gemini/config/'skills.json.bak.* >/dev/null 2>&1 && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d[\"inherits\"] is True
assert d[\"entries\"] == [{\"path\": \"~/my-skills\"}]
assert d[\"customKey\"] == 42
assert d[\"exclude\"] == [\"/.agents/skills/my-private-skill\", \"custom-glob\", \"/.agents/skills/a11y-debugging\", \"/.agents/skills/chrome-devtools\"], d
' '$H/.gemini/config/skills.json'"

# Now disable plugin -> removes managed excludes, preserves user keys/entries/custom excludes!
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":false}}}\n' > "$H/.gemini/config/config.json"
run_script
check "skills-merge (disabled): removes managed plugin excludes while preserving user keys/entries/custom excludes" \
    "[ '$CASE_RC' = 0 ] && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d[\"inherits\"] is True
assert d[\"entries\"] == [{\"path\": \"~/my-skills\"}]
assert d[\"customKey\"] == 42
assert d[\"exclude\"] == [\"/.agents/skills/my-private-skill\", \"custom-glob\"], d
' '$H/.gemini/config/skills.json'"

# 6e. Corrupt skills.json refused without --force, backed up + rewritten with --force
setup_case skills-corrupt-json
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"chrome-devtools-plugin"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"
printf '{ not valid json\n' > "$H/.gemini/config/skills.json"

run_script
check "skills-corrupt (no --force): exit 1, ERROR row, corrupt file untouched" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|antigravity skills\|' '$C/summary' >/dev/null && grep -Fx '{ not valid json' '$H/.gemini/config/skills.json' >/dev/null"

run_script --force
check "skills-corrupt (--force): exit 0, backup kept, valid skills.json written" \
    "[ '$CASE_RC' = 0 ] && ls '$H/.gemini/config/'skills.json.bak.* >/dev/null 2>&1 && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"exclude\"] == [\"/.agents/skills/chrome-devtools\"]' '$H/.gemini/config/skills.json'"

# 6f. Non-colliding third-party plugin skills (not in ~/.aitools/skills/ or retired) are NOT excluded
setup_case skills-non-colliding-plugin
stage_harness "$H"
mkdir -p "$H/.aitools/skills/retired-skill" \
    "$H/.gemini/config/plugins/foo-plugin/skills/third-party-only" \
    "$H/.gemini/config/plugins/foo-plugin/skills/retired-skill"
printf '# retired skill\n' > "$H/.aitools/skills/retired-skill/SKILL.md"
printf 'retired-skill\tretired\n' >> "$H/.aitools/skills/.aitools-skills-manifest"
printf '{"name":"foo-plugin"}\n' > "$H/.gemini/config/plugins/foo-plugin/plugin.json"
printf '# third party\n' > "$H/.gemini/config/plugins/foo-plugin/skills/third-party-only/SKILL.md"
printf '# retired\n' > "$H/.gemini/config/plugins/foo-plugin/skills/retired-skill/SKILL.md"
printf '{"plugins":{"foo-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"

run_script
check "skills-non-colliding (only non-colliding + retired): exit 0, skills.json stays absent" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.gemini/config/skills.json' ] && grep -qxF 'OK|antigravity skills|verified (no collisions)' '$C/summary'"

mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"chrome-devtools-plugin"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '# marketplace\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools/SKILL.md"
printf '{"plugins":{"foo-plugin":{"enabled":true},"chrome-devtools-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"

run_script
check "skills-non-colliding (mixed with colliding plugin): excludes ONLY colliding harness skill" \
    "[ '$CASE_RC' = 0 ] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"exclude\"] == [\"/.agents/skills/chrome-devtools\"], d' '$H/.gemini/config/skills.json'"

# 6g. Uninstalling an enabled colliding plugin cleanly removes its managed exclude while preserving user excludes
setup_case skills-uninstall-colliding-plugin
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"chrome-devtools-plugin"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '# marketplace\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools/SKILL.md"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"
printf '{\n  "inherits": true,\n  "entries": [{"path": "~/my-skills"}],\n  "customKey": 7,\n  "exclude": ["/.agents/skills/my-private-skill", "custom-glob"]\n}\n' \
    > "$H/.gemini/config/skills.json"

run_script
check "skills-uninstall (before uninstall): adds colliding plugin exclude alongside user excludes" \
    "[ '$CASE_RC' = 0 ] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"exclude\"] == [\"/.agents/skills/my-private-skill\", \"custom-glob\", \"/.agents/skills/chrome-devtools\"], d' '$H/.gemini/config/skills.json'"

rm -rf "$H/.gemini/config/plugins/chrome-devtools-plugin"
printf '{"plugins":{}}\n' > "$H/.gemini/config/config.json"
run_script
check "skills-uninstall (after uninstall): removes colliding exclude and preserves user keys/excludes" \
    "[ '$CASE_RC' = 0 ] && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d[\"inherits\"] is True
assert d[\"entries\"] == [{\"path\": \"~/my-skills\"}]
assert d[\"customKey\"] == 7
assert d[\"exclude\"] == [\"/.agents/skills/my-private-skill\", \"custom-glob\"], d
' '$H/.gemini/config/skills.json'"

# =========================================================================
# 7. POSIX python3 fallback (node hidden from PATH)
# =========================================================================
setup_case python3-fallback
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/aitools/rules" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" \
    "$H/.gemini/config/plugins/foo-plugin/skills/third-party-only" \
    "$C/no-node-bin"
printf '{"name":"aitools","version":"0.100.0"}\n' > "$H/.gemini/config/plugins/aitools/plugin.json"
printf '{"name":"chrome-devtools-plugin","version":"1.14.0"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"version":"1.14.0"}' > "$H/.gemini/config/plugins/chrome-devtools-plugin/installed_version.json"
printf '# marketplace\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools/SKILL.md"
printf '{"name":"foo-plugin"}\n' > "$H/.gemini/config/plugins/foo-plugin/plugin.json"
printf '# third party\n' > "$H/.gemini/config/plugins/foo-plugin/skills/third-party-only/SKILL.md"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true},"foo-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"
printf '{\n  "customKey": 99,\n  "exclude": ["/.agents/skills/my-private-skill"]\n}\n' > "$H/.gemini/config/skills.json"

for util in bash sh perl python3 mkdir cp rm mv cat cmp diff wc tr date uname basename dirname sed grep sort find chmod ln ls mktemp env head tail awk cut id stat; do
    u_path=$(command -v "$util" 2>/dev/null || true)
    if [ -n "$u_path" ] && [ -x "$u_path" ]; then
        ln -sf "$u_path" "$C/no-node-bin/$util"
    fi
done
rm -f "$C/no-node-bin/node"
: > "$C/summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    PATH="$C/no-node-bin" HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$SCRIPT" < /dev/null > "$C/out" 2>&1
CASE_RC=$?
check "python3 fallback (node hidden): exit 0, legacy plugin cleaned, AGENTS.md + rules + intersected skills.json succeed" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.gemini/config/plugins/aitools' ] && [ -f '$H/.gemini/config/AGENTS.md' ] && [ -f '$H/.gemini/config/rules/delegation.md' ] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"customKey\"] == 99 and d[\"exclude\"] == [\"/.agents/skills/my-private-skill\", \"/.agents/skills/chrome-devtools\"], d' '$H/.gemini/config/skills.json'"

# Uninstall colliding plugin while node remains hidden -> removes chrome-devtools exclude, keeps user custom exclude & ignores non-colliding foo-plugin
rm -rf "$H/.gemini/config/plugins/chrome-devtools-plugin"
printf '{"plugins":{"foo-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"
: > "$C/summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    PATH="$C/no-node-bin" HOME="$H" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$SCRIPT" < /dev/null > "$C/out" 2>&1
CASE_RC=$?
check "python3 fallback (node hidden, uninstall colliding plugin): removes colliding exclude, preserves user exclude, ignores non-colliding plugin" \
    "[ '$CASE_RC' = 0 ] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"customKey\"] == 99 and d[\"exclude\"] == [\"/.agents/skills/my-private-skill\"], d' '$H/.gemini/config/skills.json'"

# =========================================================================
# 8. --dry-run preview without writes
# =========================================================================
setup_case dryrun
stage_harness "$H"
mkdir -p "$H/.gemini/config/plugins/aitools" \
    "$H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"name":"aitools"}\n' > "$H/.gemini/config/plugins/aitools/plugin.json"
printf '{"name":"chrome-devtools-plugin"}\n' > "$H/.gemini/config/plugins/chrome-devtools-plugin/plugin.json"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$H/.gemini/config/config.json"

run_script --dry-run
check "dryrun: exit 0, nothing written or deleted" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.gemini/config/plugins/aitools/plugin.json' ] && [ ! -e '$H/.gemini/config/AGENTS.md' ] && [ ! -e '$H/.gemini/config/rules' ] && [ ! -e '$H/.gemini/config/skills.json' ]"
check "dryrun: summary reports dry run for agents, rules, skills" \
    "grep -qxF 'OK|antigravity agents|dry run (no files written)' '$C/summary' && grep -qxF 'OK|antigravity rules|dry run (no files written)' '$C/summary' && grep -qxF 'OK|antigravity skills|dry run (no files written)' '$C/summary'"

# =========================================================================
# 9. Isolated-HOME MDM build-deploy.sh pure extract + e2e
# =========================================================================
setup_case mdm
DOT="$C/aitools-testuser"
mkdir -p "$DOT/claude" "$H/.aitools"
printf '{"version":2,"identity":{"name":"Test","email":"t@example.invalid","github":"testuser","company":"test"},"profiles":{}}\n' \
    > "$DOT/profile.json"
printf '# Test User Instructions\n' > "$DOT/claude/CLAUDE.md"
printf '{\n  "version": 3,\n  "reposPath": "%s",\n  "repoPath": "%s",\n  "userRepoPath": "%s"\n}\n' \
    "$C" "$ROOT" "$DOT" > "$H/.aitools/config.json"

env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN \
    HOME="$H" AITOOLS_USER_REPO_PATH="$DOT" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$ROOT/scripts/build-deploy.sh" < /dev/null > "$C/out" 2>&1
MDM_BUILD_RC=$?
check "mdm: build-deploy.sh exit 0" "[ '$MDM_BUILD_RC' = 0 ]"
check "mdm: deploy/setup-user-antigravity.sh (+x) and .ps1 generated" \
    "[ -x '$DOT/deploy/setup-user-antigravity.sh' ] && [ -f '$DOT/deploy/setup-user-antigravity.ps1' ]"
check "mdm: generated setup-user-antigravity.sh passes $TB -n and inlined aitools-lib.sh" \
    "'$TB' -n '$DOT/deploy/setup-user-antigravity.sh' && ! grep -E '^source .*aitools-lib\.sh' '$DOT/deploy/setup-user-antigravity.sh' >/dev/null"
if command -v pwsh >/dev/null 2>&1; then
    check "mdm: generated setup-user-antigravity.ps1 passes pwsh ParseFile" \
        "pwsh -NoProfile -Command '\$e = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile(\"$DOT/deploy/setup-user-antigravity.ps1\", [ref]\$null, [ref]\$e); if (\$e.Count -gt 0) { \$e; exit 1 }'"
fi

MDM_H="$C/mdm-home"
mkdir -p "$MDM_H/.gemini/config/plugins/chrome-devtools-plugin/skills/chrome-devtools" "$C/mdm-logs"
printf '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}\n' > "$MDM_H/.gemini/config/config.json"
: > "$C/mdm-summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    HOME="$MDM_H" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/deploy-harness.sh" --skip-config < /dev/null > "$C/mdm-dh.out" 2>&1
MDM_DH_RC=$?
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
    HOME="$MDM_H" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/setup-user-antigravity.sh" < /dev/null > "$C/out" 2>&1
MDM_AG_RC=$?
check "mdm-e2e: deploy-harness staged USER.md + rules (no ~/.aitools/antigravity/)" \
    "[ '$MDM_DH_RC' = 0 ] && [ ! -e '$MDM_H/.aitools/antigravity' ] && [ -f '$MDM_H/.aitools/instructions/USER.md' ] && [ -f '$MDM_H/.aitools/rules/scratch.md' ]"
check "mdm-e2e: setup-user-antigravity exit 0, deployed AGENTS.md + trigger: always_on rules + anchored skills.json exclude" \
    "[ '$MDM_AG_RC' = 0 ] && [ -f '$MDM_H/.gemini/config/AGENTS.md' ] && [ -f '$MDM_H/.gemini/config/rules/scratch.md' ] && grep -Fx 'trigger: always_on' '$MDM_H/.gemini/config/rules/scratch.md' >/dev/null && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert \"/.agents/skills/chrome-devtools\" in d[\"exclude\"] and \"entries\" not in d' '$MDM_H/.gemini/config/skills.json'"

printf '\n=== test-antigravity-fanout.sh: %d PASS, %d FAIL ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
