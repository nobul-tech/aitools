#!/usr/bin/env bash
# test-setup-user-opencode.sh -- isolated-HOME tests for scripts/setup-user-opencode.sh,
# aitools-lib.sh OpenCode helpers (opencode_config_dir, opencode_is_installed),
# and MDM build-deploy.sh pure extraction.
#
# Covers:
#   - --help (exit 0, usage shown, nothing created) and unknown option (exit 1, ERROR row)
#   - Static guards: pure-extract markers, NEVER creates ~/.opencode/ or
#     ~/.config/opencode/skills/, all 6 deploy_managed_file outcomes handled
#   - Library helpers: opencode_config_dir default + OPENCODE_CONFIG_DIR override,
#     opencode_is_installed (dir vs PATH binary vs neither)
#   - Not-installed skip: neither dir nor binary -> OK|opencode|n/a (not installed),
#     creates neither ~/.config/opencode nor ~/.opencode
#   - Fresh deploy via ~/.config/opencode dir: AGENTS.md from USER.md, V2 opencode.json
#     with $schema + instructions, zero V1 keys, no ~/.opencode or skills dir
#   - Fresh deploy via opencode binary on PATH (config dir absent initially)
#   - Missing staged USER.md -> OK|opencode agents|n/a (no staged instructions),
#     opencode.json still deployed cleanly
#   - Read-then-merge: preserves experimental.subagent_depth, model, plugins,
#     permissions, policies, custom instructions; strips stale .claude/rules* overlap
#     (POSIX and backslash Windows variants); backup-before-overwrite; diff details logged
#   - Idempotent rerun: verified + zero new backup
#   - Corrupt JSON & bad instructions type refusal vs --force backup+overwrite
#   - Non-destructive legacy V1 key warning (plugin, permission, tools preserved)
#   - Non-destructive ~/.opencode/opencode.json & opencode.jsonc shadowing warning
#   - OPENCODE_CONFIG_DIR override
#   - --dry-run and AITOOLS_DRY_RUN=1 preview without writes
#   - POSIX python3 fallback when node is absent from PATH
#   - Isolated-HOME MDM build-deploy.sh copy (setup-opencode) + pure-extract
#     (setup-user-opencode) + e2e execution
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/opencode/test-setup-user-opencode.ps1). Bash 3.2 compatible.
# Usage: bash tests/opencode/test-setup-user-opencode.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/opencode/test-setup-user-opencode.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/opencode/test-setup-user-opencode.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'next if $. == 1; last unless /^#/; s/^# ?//; print' "$0"
    exit 0
fi

SUITE_START=$(date +%s)
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-user-opencode.sh"
PS1_SCRIPT="$ROOT/scripts/setup-user-opencode.ps1"
LIB_SH="$ROOT/scripts/aitools-lib.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
case "$TB" in
    /*) ;;
    *) TB="$(command -v "$TB")" ;;
esac

case "$(uname -s)" in
    Darwin) HOST_PLATFORM="macos" ;;
    *)      HOST_PLATFORM="linux" ;;
esac

TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT

# Build hermetic utility bin directories excluding any host `opencode` binary.
SAFE_BIN="$TMP_ROOT/safe-bin"
NO_NODE_BIN="$TMP_ROOT/no-node-bin"
mkdir -p "$SAFE_BIN" "$NO_NODE_BIN"
for _u in bash sh perl node python3 mkdir cp rm mv cat cmp diff wc tr date uname basename dirname sed grep sort find chmod ln ls mktemp env head tail awk cut id stat touch git tee; do
    _up=$(command -v "$_u" 2>/dev/null || true)
    if [ -n "$_up" ] && [ -x "$_up" ]; then
        ln -sf "$_up" "$SAFE_BIN/$_u"
        if [ "$_u" != "node" ]; then
            ln -sf "$_up" "$NO_NODE_BIN/$_u"
        fi
    fi
done
rm -f "$SAFE_BIN/opencode" "$NO_NODE_BIN/opencode" "$NO_NODE_BIN/node"

PASS=0
FAIL=0
C=""
H=""
CASE_RC=0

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
    CASE_RC=0
}

stage_user_md() { # home_dir [text]
    local h="$1"
    mkdir -p "$h/.aitools/instructions"
    if [ $# -ge 2 ]; then
        printf '%s' "$2" > "$h/.aitools/instructions/USER.md"
    else
        printf '# Shared User Instructions\n\nAlways prefer simple, verified solutions.\n' > "$h/.aitools/instructions/USER.md"
    fi
}

make_opencode_stub() { # bin_dir
    mkdir -p "$1"
    cat > "$1/opencode" <<'STUB'
#!/usr/bin/env bash
printf 'opencode v2.7.0\n'
exit 0
STUB
    chmod +x "$1/opencode"
}

run_script() { # extra args...
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u OPENCODE_CONFIG_DIR -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
        HOME="$H" PATH="$SAFE_BIN" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    CASE_RC=$?
}

run_script_with_path() { # custom_path extra_args...
    local p="$1"; shift
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u OPENCODE_CONFIG_DIR -u AITOOLS_ANTIGRAVITY_CONFIG_DIR \
        HOME="$H" PATH="$p" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    CASE_RC=$?
}

count_backups() { # dir pattern
    local dir="$1" pat="$2" n=0 f
    for f in "$dir"/$pat; do
        [ -e "$f" ] || continue
        n=$((n + 1))
    done
    printf '%s' "$n"
}

# =========================================================================
# 1. Static invariants, --help, and bad arguments
# =========================================================================
C=""
check "static: scripts/setup-user-opencode.sh (+x) and .ps1 exist" \
    "[ -x '$SCRIPT' ] && [ -f '$PS1_SCRIPT' ]"

check "static: pure-extract markers present in setup-user-opencode.sh and .ps1" \
    "grep -Fx '# --- BEGIN opencode body (extracted by build-deploy) ---' '$SCRIPT' >/dev/null && grep -Fx '# --- END opencode body (extracted by build-deploy) ---' '$SCRIPT' >/dev/null && grep -Fx '# --- BEGIN exit (extracted by build-deploy) ---' '$SCRIPT' >/dev/null && grep -Fx '# --- END exit (extracted by build-deploy) ---' '$SCRIPT' >/dev/null && tr -d '\r' < '$PS1_SCRIPT' | grep -Fx '# --- BEGIN opencode body (extracted by build-deploy) ---' >/dev/null && tr -d '\r' < '$PS1_SCRIPT' | grep -Fx '# --- END opencode body (extracted by build-deploy) ---' >/dev/null && tr -d '\r' < '$PS1_SCRIPT' | grep -Fx '# --- BEGIN exit (extracted by build-deploy) ---' >/dev/null && tr -d '\r' < '$PS1_SCRIPT' | grep -Fx '# --- END exit (extracted by build-deploy) ---' >/dev/null"

check "static: setup-user-opencode.{sh,ps1} NEVER create ~/.opencode/ or ~/.config/opencode/skills/" "perl -e '
    for my \$p (@ARGV) {
        open my \$fh, \"<\", \$p or exit 1;
        local \$/; my \$t = <\$fh>; close \$fh;
        \$t =~ s/\\r//g;
        # Must never mkdir/CreateDirectory/New-Item targeting .opencode or skills
        exit 1 if \$t =~ /(?:mkdir|CreateDirectory|New-Item)[^\\n]*\\.opencode/i;
        exit 1 if \$t =~ /(?:mkdir|CreateDirectory|New-Item)[^\\n]*skills/i;
    }
    exit 0;
' '$SCRIPT' '$PS1_SCRIPT'"

check "static: setup-user-opencode.{sh,ps1} handle all 6 deploy_managed_file outcomes" "perl -e '
    for my \$p (@ARGV) {
        open my \$fh, \"<\", \$p or exit 1;
        local \$/; my \$t = <\$fh>; close \$fh;
        \$t =~ s/\\r//g;
        for my \$tok (\"created\", \"updated\", \"verified\", \"accept & adopt\", \"skipped\", \"failed\") {
            exit 1 if index(\$t, \$tok) < 0;
        }
    }
    exit 0;
' '$SCRIPT' '$PS1_SCRIPT'"

setup_case help-flag
run_script --help
check "cli: --help exits 0, prints Usage, creates neither ~/.config/opencode nor ~/.opencode" \
    "[ '$CASE_RC' = 0 ] && grep -F 'Usage: setup-user-opencode.sh' '$C/out' >/dev/null && [ ! -e '$H/.config/opencode' ] && [ ! -e '$H/.opencode' ]"

setup_case bad-flag
run_script --bogus-option
check "cli: unknown flag exits 1 and records ERROR|opencode|bad arguments" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|opencode\|bad arguments\|' '$C/summary' >/dev/null"

# =========================================================================
# 2. Library helpers: opencode_config_dir & opencode_is_installed
# =========================================================================
setup_case lib-helpers
LIB_DEF=$(env -u OPENCODE_CONFIG_DIR HOME="$H" PATH="$SAFE_BIN" \
    "$TB" -c 'source "$1"; opencode_config_dir' _ "$LIB_SH" 2>"$C/out")
LIB_DEF_RC=$?
check "lib: opencode_config_dir defaults to \$HOME/.config/opencode" \
    "[ '$LIB_DEF_RC' = 0 ] && [ '$LIB_DEF' = '$H/.config/opencode' ]"

LIB_OVR=$(env OPENCODE_CONFIG_DIR="$C/custom-oc" HOME="$H" PATH="$SAFE_BIN" \
    "$TB" -c 'source "$1"; opencode_config_dir' _ "$LIB_SH" 2>"$C/out")
LIB_OVR_RC=$?
check "lib: opencode_config_dir honors OPENCODE_CONFIG_DIR override" \
    "[ '$LIB_OVR_RC' = 0 ] && [ '$LIB_OVR' = '$C/custom-oc' ]"

env -u OPENCODE_CONFIG_DIR HOME="$H" PATH="$SAFE_BIN" \
    "$TB" -c 'source "$1"; type opencode_is_installed >/dev/null && opencode_is_installed' _ "$LIB_SH" >"$C/out" 2>&1
LIB_NO_RC=$?
check "lib: opencode_is_installed returns 1 when neither dir nor binary exists" \
    "[ '$LIB_NO_RC' = 1 ]"

mkdir -p "$H/.config/opencode"
env -u OPENCODE_CONFIG_DIR HOME="$H" PATH="$SAFE_BIN" \
    "$TB" -c 'source "$1"; opencode_is_installed' _ "$LIB_SH" >"$C/out" 2>&1
LIB_DIR_RC=$?
check "lib: opencode_is_installed returns 0 when ~/.config/opencode dir exists" \
    "[ '$LIB_DIR_RC' = 0 ]"

rm -rf "$H/.config/opencode"
make_opencode_stub "$C/ocbin"
env -u OPENCODE_CONFIG_DIR HOME="$H" PATH="$C/ocbin:$SAFE_BIN" \
    "$TB" -c 'source "$1"; opencode_is_installed' _ "$LIB_SH" >"$C/out" 2>&1
LIB_BIN_RC=$?
check "lib: opencode_is_installed returns 0 when opencode binary is on PATH" \
    "[ '$LIB_BIN_RC' = 0 ]"

# =========================================================================
# 3. Not-installed presence guard
# =========================================================================
setup_case not-installed
stage_user_md "$H"
run_script
check "presence-guard: exit 0, OK|opencode|n/a (not installed), creates neither ~/.config/opencode nor ~/.opencode" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|opencode|n/a (not installed)' '$C/summary' && [ ! -e '$H/.config/opencode' ] && [ ! -e '$H/.opencode' ]"

# =========================================================================
# 4. Fresh deploy via ~/.config/opencode dir (with staged USER.md)
# =========================================================================
setup_case fresh-dir
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
run_script
check "fresh-dir: exit 0, AGENTS.md deployed matching USER.md, OK|opencode agents|1 added" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.config/opencode/AGENTS.md' ] && cmp -s '$H/.aitools/instructions/USER.md' '$H/.config/opencode/AGENTS.md' && grep -qxF 'OK|opencode agents|1 added' '$C/summary'"

check "fresh-dir: opencode.json created with V2 schema + instructions, zero V1 keys, OK|opencode config|created + DETAIL" \
    "[ -f '$H/.config/opencode/opencode.json' ] && grep -qxF 'OK|opencode config|created' '$C/summary' && grep -E '^DETAIL\|opencode config\|' '$C/summary' >/dev/null && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d == {\"\$schema\": \"https://opencode.ai/config.json\", \"instructions\": [\"~/.aitools/rules/*.md\"]}, d
for v1 in (\"plugin\", \"permission\", \"tools\"):
    assert v1 not in d, v1
' '$H/.config/opencode/opencode.json'"

check "fresh-dir: NEVER creates ~/.opencode/ or ~/.config/opencode/skills/" \
    "[ ! -e '$H/.opencode' ] && [ ! -e '$H/.config/opencode/skills' ]"

# =========================================================================
# 5. Fresh deploy via opencode binary on PATH (config dir absent initially)
# =========================================================================
setup_case fresh-bin
stage_user_md "$H"
make_opencode_stub "$C/ocbin"
run_script_with_path "$C/ocbin:$SAFE_BIN"
check "fresh-bin: exit 0, creates ~/.config/opencode, deploys AGENTS.md + V2 opencode.json, never creates ~/.opencode or skills" \
    "[ '$CASE_RC' = 0 ] && [ -d '$H/.config/opencode' ] && [ -f '$H/.config/opencode/AGENTS.md' ] && [ -f '$H/.config/opencode/opencode.json' ] && grep -qxF 'OK|opencode agents|1 added' '$C/summary' && grep -qxF 'OK|opencode config|created' '$C/summary' && [ ! -e '$H/.opencode' ] && [ ! -e '$H/.config/opencode/skills' ]"

# =========================================================================
# 6. Missing staged USER.md -> n/a (no staged instructions)
# =========================================================================
setup_case no-user-md
mkdir -p "$H/.config/opencode"
run_script
check "no-user-md: exit 0, OK|opencode agents|n/a (no staged instructions), AGENTS.md absent, opencode.json created" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|opencode agents|n/a (no staged instructions)' '$C/summary' && [ ! -e '$H/.config/opencode/AGENTS.md' ] && [ -f '$H/.config/opencode/opencode.json' ] && grep -qxF 'OK|opencode config|created' '$C/summary' && [ ! -e '$H/.opencode' ]"

# =========================================================================
# 7. Read-then-merge + stale .claude/rules* stripping + backup + idempotency
# =========================================================================
setup_case merge-and-idempotent
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
cat > "$H/.config/opencode/opencode.json" <<'JSON'
{
  "model": "anthropic/claude-opus-4-6",
  "experimental": {
    "subagent_depth": 4
  },
  "plugins": ["my-v2-plugin"],
  "permissions": {
    "bash": "allow"
  },
  "policies": {
    "strict": true
  },
  "instructions": [
    "~/notes/custom.md",
    "~/.claude/rules/*.md",
    ".claude/rules/*.md",
    "~/.claude/rules",
    ".claude/rules",
    "~\\.claude\\rules\\*.md",
    ".claude\\rules\\*.md",
    "./docs/team.md"
  ]
}
JSON
cp "$H/.config/opencode/opencode.json" "$C/orig-opencode.json"

run_script
check "merge: exit 0, OK|opencode config|updated, preserves V2 user keys + custom instructions, strips stale .claude/rules*" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|opencode config|updated' '$C/summary' && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d[\"model\"] == \"anthropic/claude-opus-4-6\", d
assert d[\"experimental\"] == {\"subagent_depth\": 4}, d
assert d[\"plugins\"] == [\"my-v2-plugin\"], d
assert d[\"permissions\"] == {\"bash\": \"allow\"}, d
assert d[\"policies\"] == {\"strict\": True}, d
assert d[\"instructions\"] == [\"~/notes/custom.md\", \"./docs/team.md\", \"~/.aitools/rules/*.md\"], d
for v1 in (\"plugin\", \"permission\", \"tools\"):
    assert v1 not in d, v1
' '$H/.config/opencode/opencode.json'"

BAK_COUNT_1=$(count_backups "$H/.config/opencode" "opencode.json.bak.*")
FIRST_BAK=""
for _bf in "$H/.config/opencode"/opencode.json.bak.*; do
    if [ -f "$_bf" ]; then FIRST_BAK="$_bf"; break; fi
done
check "merge: backup created before overwrite matching pre-merge JSON, diff logged to deploy.log" \
    "[ '$BAK_COUNT_1' = 1 ] && [ -n '$FIRST_BAK' ] && cmp -s '$C/orig-opencode.json' '$FIRST_BAK' && grep -F 'opencode.json:' '$C/logs/deploy.log' >/dev/null"

# Idempotent rerun
run_script
BAK_COUNT_2=$(count_backups "$H/.config/opencode" "opencode.json.bak.*")
check "idempotent rerun: exit 0, agents 1 verified, config verified, zero new backup" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|opencode agents|1 verified' '$C/summary' && grep -qxF 'OK|opencode config|verified' '$C/summary' && [ '$BAK_COUNT_2' = '$BAK_COUNT_1' ] && [ ! -e '$H/.opencode' ]"

# =========================================================================
# 8. Corrupt JSON refusal vs --force
# =========================================================================
setup_case corrupt-json
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
printf '{not valid json\n' > "$H/.config/opencode/opencode.json"

run_script
check "corrupt-json (default): exit 1, ERROR|opencode config|, corrupt file preserved untouched" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|opencode config\|' '$C/summary' >/dev/null && grep -Fx '{not valid json' '$H/.config/opencode/opencode.json' >/dev/null"

run_script --force
CORRUPT_BAK=$(count_backups "$H/.config/opencode" "opencode.json.bak.*")
check "corrupt-json (--force): exit 0, WARN recorded, backup kept, rewritten as valid V2 JSON" \
    "[ '$CASE_RC' = 0 ] && grep -E '^WARN\|opencode config\|' '$C/summary' >/dev/null && [ '$CORRUPT_BAK' = 1 ] && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d == {\"\$schema\": \"https://opencode.ai/config.json\", \"instructions\": [\"~/.aitools/rules/*.md\"]}, d
' '$H/.config/opencode/opencode.json'"

# Bad instructions shape (string instead of array) refused without --force
setup_case bad-instructions-type
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
printf '{"model":"x","instructions":"not-an-array"}\n' > "$H/.config/opencode/opencode.json"
run_script
check "bad-instructions-type (default): exit 1, ERROR|opencode config|, original file untouched" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|opencode config\|' '$C/summary' >/dev/null && grep -F '\"not-an-array\"' '$H/.config/opencode/opencode.json' >/dev/null"

# =========================================================================
# 9. Non-destructive legacy V1 key warning (plugin, permission, tools)
# =========================================================================
setup_case v1-keys-warn
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
cat > "$H/.config/opencode/opencode.json" <<'JSON'
{
  "plugin": ["legacy-plugin"],
  "permission": {"edit": "ask"},
  "tools": {"bash": true},
  "instructions": ["~/.claude/rules/*.md"]
}
JSON

run_script
check "v1-keys-warn: exit 0, WARN|opencode config| mentions legacy V1 keys + V2 migration, preserves existing keys while updating instructions" \
    "[ '$CASE_RC' = 0 ] && grep -E '^WARN\|opencode config\|.*plugin.*permission.*tools' '$C/summary' >/dev/null && grep -qxF 'OK|opencode config|updated' '$C/summary' && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d[\"plugin\"] == [\"legacy-plugin\"], d
assert d[\"permission\"] == {\"edit\": \"ask\"}, d
assert d[\"tools\"] == {\"bash\": True}, d
assert d[\"instructions\"] == [\"~/.aitools/rules/*.md\"], d
' '$H/.config/opencode/opencode.json'"

# Rerun when unchanged still warns non-destructively about existing V1 keys
run_script
check "v1-keys-warn (rerun verified): still warns non-destructively and reports verified" \
    "[ '$CASE_RC' = 0 ] && grep -E '^WARN\|opencode config\|' '$C/summary' >/dev/null && grep -qxF 'OK|opencode config|verified' '$C/summary'"

# =========================================================================
# 10. Non-destructive ~/.opencode/opencode.json* ancestor-shadowing warning
# =========================================================================
setup_case shadow-warn-json
stage_user_md "$H"
mkdir -p "$H/.config/opencode" "$H/.opencode"
printf '{"model":"shadow-test"}\n' > "$H/.opencode/opencode.json"

run_script
check "shadow-warn (opencode.json): exit 0, WARN|opencode| warns about ~/.opencode shadowing, does NOT delete user file" \
    "[ '$CASE_RC' = 0 ] && grep -E '^WARN\|opencode\|.*\.opencode' '$C/summary' >/dev/null && [ -f '$H/.opencode/opencode.json' ] && grep -F 'shadow-test' '$H/.opencode/opencode.json' >/dev/null"

setup_case shadow-warn-jsonc
stage_user_md "$H"
mkdir -p "$H/.config/opencode" "$H/.opencode"
printf '// comment\n{"model":"shadow-jsonc"}\n' > "$H/.opencode/opencode.jsonc"

run_script
check "shadow-warn (opencode.jsonc): exit 0, WARN|opencode| warns about ~/.opencode/opencode.jsonc, does NOT delete user file" \
    "[ '$CASE_RC' = 0 ] && grep -E '^WARN\|opencode\|.*\.opencode' '$C/summary' >/dev/null && [ -f '$H/.opencode/opencode.jsonc' ] && grep -F 'shadow-jsonc' '$H/.opencode/opencode.jsonc' >/dev/null"

# =========================================================================
# 11. OPENCODE_CONFIG_DIR override
# =========================================================================
setup_case custom-config-dir
stage_user_md "$H"
CUSTOM_OC="$C/custom-opencode"
mkdir -p "$CUSTOM_OC"
: > "$C/summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN \
    HOME="$H" PATH="$SAFE_BIN" OPENCODE_CONFIG_DIR="$CUSTOM_OC" \
    AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$SCRIPT" < /dev/null > "$C/out" 2>&1
CASE_RC=$?
check "custom-config-dir: deploys AGENTS.md + opencode.json to OPENCODE_CONFIG_DIR, never touches default ~/.config/opencode or ~/.opencode" \
    "[ '$CASE_RC' = 0 ] && [ -f '$CUSTOM_OC/AGENTS.md' ] && [ -f '$CUSTOM_OC/opencode.json' ] && [ ! -e '$H/.config/opencode' ] && [ ! -e '$H/.opencode' ]"

# =========================================================================
# 12. --dry-run and AITOOLS_DRY_RUN=1
# =========================================================================
setup_case dryrun-bin
stage_user_md "$H"
make_opencode_stub "$C/ocbin"
run_script_with_path "$C/ocbin:$SAFE_BIN" --dry-run
check "dryrun (via PATH binary): exit 0, dry-run summary rows, creates neither ~/.config/opencode nor ~/.opencode" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|opencode agents|dry run (no files written)' '$C/summary' && grep -qxF 'OK|opencode config|dry run (no files written)' '$C/summary' && [ ! -e '$H/.config/opencode' ] && [ ! -e '$H/.opencode' ]"

setup_case dryrun-env
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
printf '{"instructions":["~/.claude/rules/*.md"]}\n' > "$H/.config/opencode/opencode.json"
: > "$C/summary"
env -u AITOOLS_FORCE -u OPENCODE_CONFIG_DIR \
    HOME="$H" PATH="$SAFE_BIN" AITOOLS_DRY_RUN=1 \
    AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$SCRIPT" < /dev/null > "$C/out" 2>&1
CASE_RC=$?
DRY_BAK=$(count_backups "$H/.config/opencode" "opencode.json.bak.*")
check "dryrun (AITOOLS_DRY_RUN=1): exit 0, existing opencode.json untouched, AGENTS.md not created, zero backups" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.config/opencode/AGENTS.md' ] && grep -F '~/.claude/rules/*.md' '$H/.config/opencode/opencode.json' >/dev/null && [ '$DRY_BAK' = 0 ]"

# =========================================================================
# 13. POSIX python3 fallback when node is absent from PATH
# =========================================================================
setup_case python3-fallback
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
cat > "$H/.config/opencode/opencode.json" <<'JSON'
{
  "experimental": {"subagent_depth": 3},
  "plugins": ["v2-plug"],
  "plugin": ["legacy-v1"],
  "instructions": ["~/my-custom.md", "~/.claude/rules/*.md", ".claude/rules/*.md"]
}
JSON

run_script_with_path "$NO_NODE_BIN"
check "python3-fallback (node absent): exit 0, merges opencode.json, strips stale .claude/rules*, warns on V1 key, deploys AGENTS.md" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.config/opencode/AGENTS.md' ] && grep -qxF 'OK|opencode config|updated' '$C/summary' && grep -E '^WARN\|opencode config\|.*plugin' '$C/summary' >/dev/null && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d[\"experimental\"] == {\"subagent_depth\": 3}, d
assert d[\"plugins\"] == [\"v2-plug\"], d
assert d[\"plugin\"] == [\"legacy-v1\"], d
assert d[\"instructions\"] == [\"~/my-custom.md\", \"~/.aitools/rules/*.md\"], d
' '$H/.config/opencode/opencode.json' && [ ! -e '$H/.opencode' ]"

# Fresh create under python3 fallback
setup_case python3-fallback-fresh
stage_user_md "$H"
mkdir -p "$H/.config/opencode"
run_script_with_path "$NO_NODE_BIN"
check "python3-fallback-fresh (node absent): creates valid V2 opencode.json with \$schema + instructions" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|opencode config|created' '$C/summary' && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d == {\"\$schema\": \"https://opencode.ai/config.json\", \"instructions\": [\"~/.aitools/rules/*.md\"]}, d
' '$H/.config/opencode/opencode.json'"

# =========================================================================
# 14. Isolated-HOME MDM build-deploy.sh copy + pure-extract + e2e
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
check "mdm: deploy/setup-opencode.{sh,ps1} and deploy/setup-user-opencode.{sh,ps1} generated" \
    "[ -x '$DOT/deploy/setup-opencode.sh' ] && [ -f '$DOT/deploy/setup-opencode.ps1' ] && [ -x '$DOT/deploy/setup-user-opencode.sh' ] && [ -f '$DOT/deploy/setup-user-opencode.ps1' ]"
check "mdm: generated setup-opencode.sh and setup-user-opencode.sh pass $TB -n and have inlined aitools-lib.sh" \
    "'$TB' -n '$DOT/deploy/setup-opencode.sh' && '$TB' -n '$DOT/deploy/setup-user-opencode.sh' && ! grep -E '^source .*aitools-lib\.sh' '$DOT/deploy/setup-opencode.sh' >/dev/null && ! grep -E '^source .*aitools-lib\.sh' '$DOT/deploy/setup-user-opencode.sh' >/dev/null"
if command -v pwsh >/dev/null 2>&1; then
    check "mdm: generated setup-opencode.ps1 and setup-user-opencode.ps1 pass pwsh ParseFile" \
        "pwsh -NoProfile -Command 'foreach (\$p in @(\"$DOT/deploy/setup-opencode.ps1\", \"$DOT/deploy/setup-user-opencode.ps1\")) { \$e = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile(\$p, [ref]\$null, [ref]\$e); if (\$e.Count -gt 0) { \$e; exit 1 } }'"
fi

MDM_H="$C/mdm-home"
mkdir -p "$MDM_H/.config/opencode" "$C/mdm-logs"
: > "$C/mdm-summary"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u OPENCODE_CONFIG_DIR \
    HOME="$MDM_H" PATH="$SAFE_BIN" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/deploy-harness.sh" --skip-config < /dev/null > "$C/mdm-dh.out" 2>&1
MDM_DH_RC=$?
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u OPENCODE_CONFIG_DIR \
    HOME="$MDM_H" PATH="$SAFE_BIN" AITOOLS_LOG_DIR="$C/mdm-logs" AITOOLS_SUMMARY_FILE="$C/mdm-summary" \
    "$TB" "$DOT/deploy/setup-user-opencode.sh" < /dev/null > "$C/out" 2>&1
MDM_OC_RC=$?
check "mdm-e2e: deploy-harness + setup-user-opencode exit 0, deployed AGENTS.md + V2 opencode.json, never created ~/.opencode or skills" \
    "[ '$MDM_DH_RC' = 0 ] && [ '$MDM_OC_RC' = 0 ] && [ -f '$MDM_H/.config/opencode/AGENTS.md' ] && [ -f '$MDM_H/.config/opencode/opencode.json' ] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert d[\"instructions\"] == [\"~/.aitools/rules/*.md\"], d' '$MDM_H/.config/opencode/opencode.json' && [ ! -e '$MDM_H/.opencode' ] && [ ! -e '$MDM_H/.config/opencode/skills' ]"

printf '\n%d passed, %d failed (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$HOST_PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
