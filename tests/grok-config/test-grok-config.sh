#!/usr/bin/env bash
# test-grok-config.sh -- tests for the Grok Build config.toml merge in
# scripts/aitools-lib.sh: grok_config_render (profile.json grok.config leaves +
# the current config.toml -> line protocol + merged text) and grok_config_merge
# (backup, atomic write, validation by re-render, restore on failure).
#
# Golden cases: every directory under tests/grok-config/fixtures/ holds
# profile.json, an optional config.toml (absent = no target file),
# expected.out (the protocol, byte for byte) and an optional expected.toml (the
# merged text, byte for byte; absent = the renderer writes no file). The .ps1
# harness (tests/grok-config/test-grok-config.ps1) runs the same fixtures with
# Get-GrokConfigMerge, so both languages give the same bytes.
# Wrapper cases run grok_config_merge with HOME and GROK_HOME under the test's
# temp dir: apply twice, missing target, dry run, a corrupt target, and a
# validation failure (AITOOLS_TEST_GROK_RENDER_BROKEN=1, honoured only in tests).
#
# Safe to re-run: every case works in a temp dir (removed on exit); the real
# HOME and ~/.grok are never read or written.
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness runs the bash library on macOS/Linux and refuses Windows.
# Platform: macOS, Linux. Exit 1 if any case fails.
# Spec: plans/grok-build-profile-deploy/implementation-plan.md "Global
# Constraints"; .claude/rules/config-file-safety.md.
#
# Usage: bash tests/grok-config/test-grok-config.sh [--bash-only] [--help]
#   --bash-only  accepted for compatibility: the harness always runs only .sh
#   AITOOLS_TEST_BASH=/bin/bash runs the library under that bash (CI: macOS 3.2)

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment), so neither a uname shim
# on PATH nor an exported OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/grok-config/test-grok-config.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/grok-config/test-grok-config.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

for arg in "$@"; do
    case "$arg" in
        --help|-h) perl -ne 'print if $. >= 2 && $. <= 29' "$0"; exit 0 ;;
        --bash-only) ;;
        *) printf 'Unknown option: %s (see --help)\n' "$arg"; exit 1 ;;
    esac
done
TB="${AITOOLS_TEST_BASH:-bash}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$ROOT/scripts/aitools-lib.sh"
FIX="$ROOT/tests/grok-config/fixtures"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS=0
FAIL=0

check() {  # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"; PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1))
        if [ -n "${C:-}" ] && [ -f "$C/out" ]; then
            perl -pe 's/^/      | /' "$C/out"
        fi
    fi
}

# lib_run FUNC ARGS...: run one library function in a fresh "$TB" with
# set -euo pipefail (as a setup script does), HOME and GROK_HOME under the case
# dir. grok_config_merge also prints its three result variables to $C/vars.
lib_run() {
    env HOME="$C/home" GROK_HOME="$C/grok" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" -c '
            set -euo pipefail
            . "$1"; shift
            logging_init test-grok-config
            "$@"
            if [ "$1" = grok_config_merge ]; then
                printf "STATUS=%s\nREASON=%s\n--RESULT--\n%s\n" "$GROK_CONFIG_STATUS" "$GROK_CONFIG_REASON" "$GROK_CONFIG_RESULT" > "'"$C"'/vars"
            elif [ "$1" = toml_config_merge ]; then
                printf "STATUS=%s\nREASON=%s\n--RESULT--\n%s\n" "$TOML_CONFIG_STATUS" "$TOML_CONFIG_REASON" "$TOML_CONFIG_RESULT" > "'"$C"'/vars"
            fi
        ' _ "$LIB" "$@"
}

setup_case() {
    C="$TMP_ROOT/$1"
    mkdir -p "$C/home" "$C/logs"
    : > "$C/summary"
}

mtime() { perl -e 'print +(stat $ARGV[0])[9]' "$1"; }
# 2>/dev/null: ls fails only when DIR does not exist (a case that writes
# nothing); grep -c then prints 0, which is the count the checks compare
baks() { ls -A "$1" 2>/dev/null | grep -c '^config\.toml\.bak\.'; }
# others DIR: the number of entries in DIR other than config.toml and its
# backups (a leftover config.toml.aitools-tmp.* counts)
others() { ls -A "$1" | grep -Evc '^config\.toml$|^config\.toml\.bak\.'; }
var() { perl -ne 'print $1 if /^\Q'"$1"'\E=(.*)$/' "$C/vars"; }

# --- golden cases: grok_config_render on every fixture -----------------------
CASES=$(ls "$FIX")
check "fixtures: found (30 or more)" "[ \"\$(printf '%s\n' \"\$CASES\" | wc -l | tr -d ' ')\" -ge 30 ]"
for f in $CASES; do
    setup_case "render-$f"
    F="$FIX/$f"
    if [ -f "$F/config.toml" ]; then cp "$F/config.toml" "$C/config.toml"; fi
    lib_run grok_config_render "$F/profile.json" "$C/config.toml" "$C/merged.toml" > "$C/out" 2> "$C/err"
    echo $? > "$C/rc"
    check "$f: exit 0, nothing on stderr" "[ \"\$(cat '$C/rc')\" = 0 ] && [ ! -s '$C/err' ]"
    check "$f: protocol equals expected.out" "cmp -s '$C/out' '$F/expected.out'"
    if [ -f "$F/expected.toml" ]; then
        check "$f: merged text equals expected.toml" "cmp -s '$C/merged.toml' '$F/expected.toml'"
    else
        check "$f: no merged text written" "[ ! -e '$C/merged.toml' ]"
    fi
    if [ -f "$F/config.toml" ]; then
        check "$f: target untouched by the renderer" "cmp -s '$C/config.toml' '$F/config.toml'"
    else
        check "$f: no target created by the renderer" "[ ! -e '$C/config.toml' ]"
    fi
done

# Every expected.toml is a fixed point: rendering it again reports unchanged
for f in $CASES; do
    F="$FIX/$f"
    [ -f "$F/expected.toml" ] || continue
    setup_case "fixed-$f"
    cp "$F/expected.toml" "$C/config.toml"
    lib_run grok_config_render "$F/profile.json" "$C/config.toml" "$C/merged.toml" > "$C/out" 2>&1
    # WARN lines (unsupported leaves) repeat on every render; nothing else may
    check "$f: expected.toml renders unchanged" "[ \"\$(grep -v '^WARN: ' '$C/out')\" = 'STATUS: unchanged' ] && [ ! -e '$C/merged.toml' ]"
done

# --- wrapper: apply twice on an existing target -----------------------------
setup_case twice
mkdir -p "$C/grok"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
echo $? > "$C/rc"
check "twice: first run exit 0, status updated" "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = updated ]"
check "twice: target equals f02 expected.toml" "cmp -s '$C/grok/config.toml' '$FIX/f02/expected.toml'"
check "twice: one backup, holding the old bytes" "[ \"\$(baks '$C/grok')\" = 1 ] && cmp -s '$C/grok/'config.toml.bak.* '$FIX/f02/config.toml'"
check "twice: GROK_CONFIG_RESULT is the protocol" "perl -ne 'print if \$f; \$f = 1 if /^--RESULT--\$/' '$C/vars' | cmp -s - '$FIX/f02/expected.out'"
check "twice: no temp file left in the target dir" "[ \"\$(others '$C/grok')\" = 0 ]"
touch -t 202001010000 "$C/grok/config.toml"
M1=$(mtime "$C/grok/config.toml")
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "twice: second run status unchanged" "[ \"\$(var STATUS)\" = unchanged ]"
check "twice: second run leaves bytes and mtime" "cmp -s '$C/grok/config.toml' '$FIX/f02/expected.toml' && [ \"\$(mtime '$C/grok/config.toml')\" = '$M1' ]"
check "twice: second run made no backup" "[ \"\$(baks '$C/grok')\" = 1 ]"

# --- wrapper: missing target (and missing GROK_HOME dir) ---------------------
setup_case created
lib_run grok_config_merge "$FIX/f01/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "created: status created, file equals f01 expected.toml" "[ \"\$(var STATUS)\" = created ] && cmp -s '$C/grok/config.toml' '$FIX/f01/expected.toml'"
check "created: no backup" "[ \"\$(baks '$C/grok')\" = 0 ]"
lib_run grok_config_merge "$FIX/f01/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "created: second run unchanged, still no backup" "[ \"\$(var STATUS)\" = unchanged ] && [ \"\$(baks '$C/grok')\" = 0 ]"

# --- wrapper: dry run writes nothing -----------------------------------------
setup_case dry
mkdir -p "$C/grok"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" true > "$C/out" 2>&1
check "dry: status updated, protocol set" "[ \"\$(var STATUS)\" = updated ] && grep -qxF 'STATUS: updated' '$C/vars'"
check "dry: target byte-identical, no backup, no other file" "cmp -s '$C/grok/config.toml' '$FIX/f02/config.toml' && [ \"\$(ls -A '$C/grok')\" = config.toml ]"
setup_case drycreate
lib_run grok_config_merge "$FIX/f01/profile.json" "$C/grok/config.toml" true > "$C/out" 2>&1
check "drycreate: status created, no dir or file created" "[ \"\$(var STATUS)\" = created ] && [ ! -e '$C/grok' ]"

# --- wrapper: corrupt target is never rewritten ------------------------------
setup_case corrupt
mkdir -p "$C/grok"
cp "$FIX/f06/config.toml" "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f06/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
echo $? > "$C/rc"
check "corrupt: exit 0, status error-corrupt, reason line 3" "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = error-corrupt ] && [ \"\$(var REASON)\" = 'line 3: not a TOML line' ]"
check "corrupt: target byte-identical, no backup" "cmp -s '$C/grok/config.toml' '$FIX/f06/config.toml' && [ \"\$(baks '$C/grok')\" = 0 ]"

# --- wrapper: n/a and error-profile write nothing ----------------------------
setup_case na
mkdir -p "$C/grok"
cp "$FIX/f16/config.toml" "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f16/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "na: status n/a, target byte-identical" "[ \"\$(var STATUS)\" = n/a ] && cmp -s '$C/grok/config.toml' '$FIX/f16/config.toml' && [ \"\$(baks '$C/grok')\" = 0 ]"
setup_case badprofile
lib_run grok_config_merge "$FIX/f17/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "badprofile: status error-profile with its reason, nothing created" "[ \"\$(var STATUS)\" = error-profile ] && [ \"\$(var REASON)\" = 'profile.json is not valid JSON' ] && [ ! -e '$C/grok' ]"

# --- wrapper: validation failure restores the original bytes -----------------
setup_case broken
mkdir -p "$C/grok"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
AITOOLS_TEST_GROK_RENDER_BROKEN=1 lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "broken: status error-validate with a reason" "[ \"\$(var STATUS)\" = error-validate ] && [ -n \"\$(var REASON)\" ]"
check "broken: original bytes restored" "cmp -s '$C/grok/config.toml' '$FIX/f02/config.toml'"
check "broken: no temp file left" "[ \"\$(others '$C/grok')\" = 0 ]"
setup_case brokencreate
AITOOLS_TEST_GROK_RENDER_BROKEN=1 lib_run grok_config_merge "$FIX/f01/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "brokencreate: status error-validate, created file removed" "[ \"\$(var STATUS)\" = error-validate ] && [ ! -e '$C/grok/config.toml' ]"

# --- wrapper: the validation renderer itself fails ---------------------------
# AITOOLS_TEST_GROK_RENDER_BROKEN=crash makes the validation render exit 3 with
# "simulated renderer crash" on stderr; that text must reach the reason
setup_case crash
mkdir -p "$C/grok"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
AITOOLS_TEST_GROK_RENDER_BROKEN=crash lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "crash: status error-validate, reason carries the renderer's stderr" "[ \"\$(var STATUS)\" = error-validate ] && var REASON | grep -F 'simulated renderer crash' >/dev/null"
check "crash: original bytes restored, no temp file left" "cmp -s '$C/grok/config.toml' '$FIX/f02/config.toml' && [ \"\$(others '$C/grok')\" = 0 ]"

# --- wrapper: a symlinked target is written through, the link kept ----------
setup_case symlink
mkdir -p "$C/grok" "$C/real"
cp "$FIX/f02/config.toml" "$C/real/config.toml"
ln -s "$C/real/config.toml" "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "symlink: status updated, link still a link to the same file" "[ \"\$(var STATUS)\" = updated ] && [ -L '$C/grok/config.toml' ] && [ \"\$(readlink '$C/grok/config.toml')\" = '$C/real/config.toml' ]"
check "symlink: resolved file holds the merge" "cmp -s '$C/real/config.toml' '$FIX/f02/expected.toml'"
check "symlink: backup beside the resolved file, none beside the link" "[ \"\$(baks '$C/real')\" = 1 ] && [ \"\$(baks '$C/grok')\" = 0 ] && [ \"\$(others '$C/real')\" = 0 ] && [ \"\$(ls -A '$C/grok')\" = config.toml ]"
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "symlink: second run unchanged, link kept" "[ \"\$(var STATUS)\" = unchanged ] && [ -L '$C/grok/config.toml' ] && [ \"\$(baks '$C/real')\" = 1 ]"
# A relative link to a file that does not exist yet: the file is created there
setup_case symlinkdangling
mkdir -p "$C/grok" "$C/real"
ln -s ../real/config.toml "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f01/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "symlinkdangling: status created through the link, link kept" "[ \"\$(var STATUS)\" = created ] && [ -L '$C/grok/config.toml' ] && cmp -s '$C/real/config.toml' '$FIX/f01/expected.toml'"
setup_case symlinkbroken
mkdir -p "$C/grok" "$C/real"
cp "$FIX/f02/config.toml" "$C/real/config.toml"
ln -s "$C/real/config.toml" "$C/grok/config.toml"
AITOOLS_TEST_GROK_RENDER_BROKEN=1 lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "symlinkbroken: error-validate restores the resolved file, link kept" "[ \"\$(var STATUS)\" = error-validate ] && [ -L '$C/grok/config.toml' ] && cmp -s '$C/real/config.toml' '$FIX/f02/config.toml' && [ \"\$(others '$C/real')\" = 0 ]"

# --- the hook is honoured only when set to 1 ---------------------------------
setup_case hookoff
AITOOLS_TEST_GROK_RENDER_BROKEN=0 lib_run grok_config_merge "$FIX/f01/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "hookoff: AITOOLS_TEST_GROK_RENDER_BROKEN=0 writes normally" "[ \"\$(var STATUS)\" = created ] && cmp -s '$C/grok/config.toml' '$FIX/f01/expected.toml'"

# --- script: setup-user-cursor.sh step 6 ------------------------------------
# Runs the script (not the library) under an isolated HOME. GROK_HOME is the
# case dir except the unset case. rg and agent are stubs, first on PATH, the
# way the cursor suites stub them. A fixture dotprofile is profile.json plus
# config.json userRepoPath, as those suites point at a dotprofile. The real
# HOME is never the target: AITOOLS_USER_REPO_PATH is unset so a developer
# shell cannot redirect the resolver at the live dotprofile.
CURSOR_SCRIPT="$ROOT/scripts/setup-user-cursor.sh"
RETIRED_STEP3='Step 3: ~/.cursor/cli-config.json is no longer managed (Grok Build reads ~/.grok/config.toml) -- left unchanged'

script_home() {  # name
    setup_case "script-$1"
    mkdir -p "$C/bin" "$C/home/.aitools" "$C/dp" "$C/grok" "$C/home/.cursor"
    printf '#!/usr/bin/env bash\necho "ripgrep 14.1.0"\n' > "$C/bin/rg"
    printf '#!/usr/bin/env bash\necho "2026.05.21-stub"\n' > "$C/bin/agent"
    chmod +x "$C/bin/rg" "$C/bin/agent"
}

use_fixture() {  # f01, f02, ...
    cp "$FIX/$1/profile.json" "$C/dp/profile.json"
    printf '{"userRepoPath":"%s","machineAlias":"m1"}\n' "$C/dp" > "$C/home/.aitools/config.json"
}

# run_setup MODE: grok (GROK_HOME=$C/grok), dry (same, AITOOLS_DRY_RUN=1),
# nogrok (GROK_HOME unset).
run_setup() {
    case "$1" in
        grok)
            env -u AITOOLS_USER_REPO_PATH \
                HOME="$C/home" GROK_HOME="$C/grok" PATH="$C/bin:$PATH" \
                AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
                "$TB" "$CURSOR_SCRIPT" < /dev/null > "$C/out" 2>&1
            ;;
        dry)
            env -u AITOOLS_USER_REPO_PATH \
                HOME="$C/home" GROK_HOME="$C/grok" PATH="$C/bin:$PATH" \
                AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
                AITOOLS_DRY_RUN=1 \
                "$TB" "$CURSOR_SCRIPT" < /dev/null > "$C/out" 2>&1
            ;;
        nogrok)
            env -u AITOOLS_USER_REPO_PATH -u GROK_HOME \
                HOME="$C/home" PATH="$C/bin:$PATH" \
                AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
                "$TB" "$CURSOR_SCRIPT" < /dev/null > "$C/out" 2>&1
            ;;
    esac
    echo $? > "$C/rc"
}

row_has() { grep -xF "$1" "$C/summary" >/dev/null; }
log_has() { perl -pe 's/\e\[[0-9;]*m//g' "$C/logs/deploy.log" | grep -F "$1" >/dev/null; }
plant_cli_config() {
    printf '{"version":1,"kept":true}\n' > "$C/home/.cursor/cli-config.json"
    cp "$C/home/.cursor/cli-config.json" "$C/cli-before"
    touch -t 202001010000 "$C/home/.cursor/cli-config.json"
    CLI_MTIME=$(mtime "$C/home/.cursor/cli-config.json")
}

# fresh home: created with f01 + managed fleet defaults ([compat.cursor] 5 keys = false),
# and an existing cli-config.json is left byte-for-byte (step 3 retired: no backup either)
script_home fresh
use_fixture f01
plant_cli_config
run_setup grok
check "script fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script fresh: OK grok config created" "row_has 'OK|grok config|created'"
check "script fresh: file has f01 keys and all 5 [compat.cursor] fleet defaults" \
    "grep -qxF 'enabled = false' '$C/grok/config.toml' && grep -qxF 'agents = false' '$C/grok/config.toml' && grep -qxF 'hooks = false' '$C/grok/config.toml' && grep -qxF 'mcps = false' '$C/grok/config.toml' && grep -qxF 'rules = false' '$C/grok/config.toml' && grep -qxF 'skills = false' '$C/grok/config.toml' && grep -qxF 'default = \"claude-opus-5-5[fast=false,context=1m]\"' '$C/grok/config.toml' && grep -qxF 'auto_compact_threshold_percent = 100' '$C/grok/config.toml'"
check "script fresh: Step 6 log line" "log_has 'Step 6: Grok Build config.toml'"
check "script fresh: retired step 3 log line" "log_has '$RETIRED_STEP3'"
check "script fresh: cli-config.json bytes and mtime unchanged" "cmp -s '$C/home/.cursor/cli-config.json' '$C/cli-before' && [ \"\$(mtime '$C/home/.cursor/cli-config.json')\" = '$CLI_MTIME' ]"
check "script fresh: no cli-config.json.bak" "! ls -A '$C/home/.cursor' | grep -F 'cli-config.json.bak.' >/dev/null"
cp "$C/grok/config.toml" "$C/fresh-after"
touch -t 202001010000 "$C/grok/config.toml"
FRESH_MTIME=$(mtime "$C/grok/config.toml")
: > "$C/summary"
run_setup grok
check "script fresh rerun: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script fresh rerun: OK grok config verified" "row_has 'OK|grok config|verified'"
check "script fresh rerun: bytes and mtime unchanged" "cmp -s '$C/grok/config.toml' '$C/fresh-after' && [ \"\$(mtime '$C/grok/config.toml')\" = '$FRESH_MTIME' ]"

# Jose's live shape (f02): updated with f02 + 5 [compat.cursor] fleet defaults
script_home live
use_fixture f02
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
run_setup grok
check "script live: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script live: OK grok config updated" "row_has 'OK|grok config|updated'"
check "script live: file preserves user sections and writes f02 + 5 [compat.cursor] fleet defaults" \
    "grep -qxF 'installer = \"brew\"' '$C/grok/config.toml' && grep -qxF 'permission_mode = \"always-approve\"' '$C/grok/config.toml' && grep -qxF 'agents = false' '$C/grok/config.toml' && grep -qxF 'hooks = false' '$C/grok/config.toml' && grep -qxF 'mcps = false' '$C/grok/config.toml' && grep -qxF 'rules = false' '$C/grok/config.toml' && grep -qxF 'skills = false' '$C/grok/config.toml'"
check "script live: DETAIL added pruning" "row_has 'DETAIL|grok config|compaction.pruning.enabled = false'"
check "script live: DETAIL added compat.cursor fleet defaults" "row_has 'DETAIL|grok config|compat.cursor.rules = false' && row_has 'DETAIL|grok config|compat.cursor.agents = false' && row_has 'DETAIL|grok config|compat.cursor.skills = false' && row_has 'DETAIL|grok config|compat.cursor.hooks = false' && row_has 'DETAIL|grok config|compat.cursor.mcps = false'"
check "script live: DETAIL changed default" "row_has 'DETAIL|grok config|models.default: \"claude-opus-5-5\" -> \"claude-opus-5-5[fast=false,context=1m]\"'"
check "script live: DETAIL added threshold" "row_has 'DETAIL|grok config|session.auto_compact_threshold_percent = 100'"

# malformed target: ERROR, exit 1, bytes kept
script_home bad
use_fixture f06
cp "$FIX/f06/config.toml" "$C/grok/config.toml"
run_setup grok
check "script bad: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "script bad: ERROR grok config not merged" "row_has 'ERROR|grok config|config.toml not merged|line 3: not a TOML line'"
check "script bad: target byte-identical" "cmp -s '$C/grok/config.toml' '$FIX/f06/config.toml'"

# profile with no grok.config: still writes managed fleet defaults ([compat.cursor] = false)
script_home noconfig
use_fixture f16
run_setup grok
check "script noconfig: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script noconfig: OK grok config created (fleet defaults applied)" "row_has 'OK|grok config|created'"
check "script noconfig: all 5 [compat.cursor] fleet defaults written" \
    "grep -qxF 'agents = false' '$C/grok/config.toml' && grep -qxF 'hooks = false' '$C/grok/config.toml' && grep -qxF 'mcps = false' '$C/grok/config.toml' && grep -qxF 'rules = false' '$C/grok/config.toml' && grep -qxF 'skills = false' '$C/grok/config.toml'"

# no dotprofile (but GROK_HOME exists): still writes managed fleet defaults
script_home nodp
run_setup grok
check "script nodp: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script nodp: OK grok config created (fleet defaults applied without dotprofile)" "row_has 'OK|grok config|created'"
check "script nodp: all 5 [compat.cursor] fleet defaults written" \
    "grep -qxF 'agents = false' '$C/grok/config.toml' && grep -qxF 'hooks = false' '$C/grok/config.toml' && grep -qxF 'mcps = false' '$C/grok/config.toml' && grep -qxF 'rules = false' '$C/grok/config.toml' && grep -qxF 'skills = false' '$C/grok/config.toml'"

# presence guard: GROK_DIR absent -> OK n/a (not installed), dir NOT created
script_home notinstalled
use_fixture f01
rmdir "$C/grok"
run_setup grok
check "script notinstalled (missing GROK_HOME): exit 0, n/a (not installed), dir not created" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && row_has 'OK|grok config|n/a (not installed)' && [ ! -e '$C/grok' ]"
: > "$C/summary"
run_setup nogrok
check "script notinstalled (missing ~/.grok): exit 0, n/a (not installed), ~/.grok not created" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && row_has 'OK|grok config|n/a (not installed)' && [ ! -e '$C/home/.grok' ]"

# profile override: profile compat.cursor.rules=true overrides default false while keeping sibling defaults
script_home override
printf '{"version":"2.1","grok":{"config":{"compat":{"cursor":{"rules":true}}}}}\n' > "$C/dp/profile.json"
printf '{"userRepoPath":"%s","machineAlias":"m1"}\n' "$C/dp" > "$C/home/.aitools/config.json"
run_setup grok
check "script override: exit 0, rules=true overrides default while sibling compat.cursor defaults stay false" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && row_has 'OK|grok config|created' && grep -qxF 'rules = true' '$C/grok/config.toml' && grep -qxF 'agents = false' '$C/grok/config.toml' && grep -qxF 'hooks = false' '$C/grok/config.toml' && grep -qxF 'mcps = false' '$C/grok/config.toml' && grep -qxF 'skills = false' '$C/grok/config.toml'"

# dry run creates nothing
script_home dry
use_fixture f01
run_setup dry
check "script dry: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script dry: OK dry-run would create" "row_has 'OK|grok config|dry-run: would create'"
check "script dry: no file written" "[ ! -e '$C/grok/config.toml' ]"

# dry run on a target the profile would change: the row is would update, and
# the file is not written (review minor 2). The bash step 6 already has this arm.
script_home dryupdate
use_fixture f02
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
cp "$C/grok/config.toml" "$C/dryupdate-before"
run_setup dry
check "script dryupdate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script dryupdate: OK dry-run would update" "row_has 'OK|grok config|dry-run: would update'"
check "script dryupdate: target byte-identical" "cmp -s '$C/grok/config.toml' '$C/dryupdate-before'"

# dry run on a target already equal to the profile + defaults: the row is verified, and
# the bytes and mtime stay (review minor 2). Unchanged is verified in a dry run.
script_home dryverified
use_fixture f01
run_setup grok
cp "$C/grok/config.toml" "$C/dryverified-before"
touch -t 202001010000 "$C/grok/config.toml"
DRY_MTIME=$(mtime "$C/grok/config.toml")
: > "$C/summary"
run_setup dry
check "script dryverified: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script dryverified: OK verified" "row_has 'OK|grok config|verified'"
check "script dryverified: bytes and mtime unchanged" "cmp -s '$C/grok/config.toml' '$C/dryverified-before' && [ \"\$(mtime '$C/grok/config.toml')\" = '$DRY_MTIME' ]"

# GROK_HOME unset with ~/.grok present: the file is $HOME/.grok/config.toml
script_home nohome
mkdir -p "$C/home/.grok"
use_fixture f01
run_setup nogrok
check "script nohome: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "script nohome: OK grok config created" "row_has 'OK|grok config|created'"
check "script nohome: file is HOME/.grok/config.toml with f01 + fleet defaults" \
    "[ -f '$C/home/.grok/config.toml' ] && grep -qxF 'agents = false' '$C/home/.grok/config.toml' && grep -qxF 'default = \"claude-opus-5-5[fast=false,context=1m]\"' '$C/home/.grok/config.toml'"
check "script nohome: GROK_HOME path not used" "[ ! -e '$C/grok/config.toml' ]"

# --- B1 regression: Perl -- separator & pure-bash _grok_config_field ---------
setup_case b1-perl-dash
B1_MARK="$C/pwned"
B1_ARG="-e system(\"touch\",\"$B1_MARK\")"
lib_run grok_config_render "$B1_ARG" "$C/config.toml" "$C/merged.toml" > "$C/out" 2> "$C/err"
check "b1 render: leading -e profile arg does not execute perl" "[ ! -e '$B1_MARK' ] && grep -qxF 'STATUS: error-profile' '$C/out'"
mkdir -p "$C/sub"
ln -s "$C/sub/real.toml" "$C/$B1_ARG"
lib_run _grok_config_resolve "$C/$B1_ARG" > "$C/out" 2> "$C/err"
check "b1 resolve: leading -e path does not execute perl" "[ ! -e '$B1_MARK' ]"
env HOME="$C/home" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" -c 'set -euo pipefail; . "$1"; _grok_config_field "STATUS: ok" "\\E/; system(\"touch\",\"$2\"); /" >/dev/null' _ "$LIB" "$B1_MARK"
check "b1 field: metachar field arg does not execute perl" "[ ! -e '$B1_MARK' ]"

# --- B2 regression: symlink planted at predictable PID temp path -------------
setup_case b2-symlink-tmp
mkdir -p "$C/grok"
printf 'VICTIM_ORIGINAL\n' > "$C/victim"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
env HOME="$C/home" GROK_HOME="$C/grok" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" -c '
        set -euo pipefail
        . "$1"; logging_init test-grok-config
        ln -s "$2" "$3.aitools-tmp.$$"
        grok_config_merge "$4" "$3" false
        printf "STATUS=%s\nREASON=%s\n" "$GROK_CONFIG_STATUS" "$GROK_CONFIG_REASON" > "$5"
    ' _ "$LIB" "$C/victim" "$C/grok/config.toml" "$FIX/f02/profile.json" "$C/vars" > "$C/out" 2>&1
check "b2 symlink tmp: status updated, victim untouched, target not a symlink" "[ \"\$(var STATUS)\" = updated ] && [ \"\$(cat '$C/victim')\" = VICTIM_ORIGINAL ] && [ ! -L '$C/grok/config.toml' ] && cmp -s '$C/grok/config.toml' '$FIX/f02/expected.toml'"

# --- B3 regression: [[array_of_tables]] with repeated [array.subtable] -------
setup_case b3-array-subtable
mkdir -p "$C/grok"
printf '{"grok":{"config":{"models":{"default":"x"}}}}\n' > "$C/profile.json"
printf '[[providers]]\nname = "a"\n[providers.headers]\nx = "1"\n\n[[providers]]\nname = "b"\n[providers.headers]\nx = "2"\n' > "$C/grok/config.toml"
lib_run grok_config_merge "$C/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "b3 array subtable: valid repeated [providers.headers] merges cleanly" "[ \"\$(var STATUS)\" = updated ] && grep -qxF 'default = \"x\"' '$C/grok/config.toml' && [ \"\$(grep -c '^\[providers\.headers\]$' '$C/grok/config.toml')\" = 2 ]"
setup_case b3-array-subtable-dup
printf '{"grok":{"config":{"models":{"default":"x"}}}}\n' > "$C/profile.json"
printf '[[providers]]\nname = "a"\n[providers.headers]\nx = "1"\n[providers.headers]\ny = "2"\n' > "$C/config.toml"
lib_run grok_config_render "$C/profile.json" "$C/config.toml" "$C/merged.toml" > "$C/out" 2> "$C/err"
check "b3 dup subtable in same element: rejected as error-corrupt" "grep -qxF 'STATUS: error-corrupt' '$C/out'"

# --- B4 regression: NUL-byte key delimiter isolation -------------------------
setup_case b4-nul-key
mkdir -p "$C/grok"
printf '{"grok":{"config":{"a":{"b\\u0000c":"NEW_VAL"}}}}\n' > "$C/profile.json"
printf '["a\\u0000b"]\nc = "ORIGINAL_UNRELATED"\n' > "$C/grok/config.toml"
lib_run grok_config_merge "$C/profile.json" "$C/grok/config.toml" false > "$C/out" 2>&1
check "b4 nul key: unrelated [a\\u0000b].c preserved and a.\"b\\u0000c\" added" "[ \"\$(var STATUS)\" = updated ] && grep -qxF 'c = \"ORIGINAL_UNRELATED\"' '$C/grok/config.toml' && grep -qxF '\"b\\u0000c\" = \"NEW_VAL\"' '$C/grok/config.toml'"
setup_case b4-nul-distinct
printf '{"grok":{"config":{"a\\u0000b":{"x":1},"a":{"b":{"y":2}}}}}\n' > "$C/profile.json"
printf '"a\\u0000b" = 1\na.b = 2\n' > "$C/existing.toml"
lib_run grok_config_render "$C/profile.json" "$C/missing.toml" "$C/merged.toml" > "$C/out" 2> "$C/err"
check "b4 nul new tables: distinct tables not collapsed" "grep -qxF 'STATUS: created' '$C/out' && grep -qxF '[\"a\\u0000b\"]' '$C/merged.toml' && grep -qxF '[a.b]' '$C/merged.toml'"
printf '{"grok":{"config":{"z":3}}}\n' > "$C/profile2.json"
lib_run grok_config_render "$C/profile2.json" "$C/existing.toml" "$C/merged2.toml" > "$C/out" 2> "$C/err"
check "b4 nul existing keys: \"a\\u0000b\" and a.b accepted as distinct" "grep -qxF 'STATUS: updated' '$C/out'"

# --- B5 regression: no false DETAIL rows on error-validate -------------------
script_home b5-nodetail
use_fixture f02
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
env -u AITOOLS_USER_REPO_PATH \
    HOME="$C/home" GROK_HOME="$C/grok" PATH="$C/bin:$PATH" \
    AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    AITOOLS_TEST_GROK_RENDER_BROKEN=1 \
    "$TB" "$CURSOR_SCRIPT" < /dev/null > "$C/out" 2>&1
echo $? > "$C/rc"
check "b5 error-validate: exit 1, ERROR row, zero DETAIL rows, original bytes kept" "[ \"\$(cat '$C/rc')\" = 1 ] && grep -q '^ERROR|grok config|config.toml not merged|' '$C/summary' && ! grep -q '^DETAIL|grok config|' '$C/summary' && cmp -s '$C/grok/config.toml' '$FIX/f02/config.toml'"

# --- B6 regression: failing perl returns error-render without crash or leak --
setup_case b6-perl-fail
mkdir -p "$C/badbin" "$C/mytmp" "$C/grok"
printf '#!/bin/sh\necho "perl broken" >&2\nexit 127\n' > "$C/badbin/perl"
chmod +x "$C/badbin/perl"
env HOME="$C/home" GROK_HOME="$C/grok" TMPDIR="$C/mytmp" PATH="$C/badbin:$PATH" \
    AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" -c '
        set -euo pipefail
        . "$1"; logging_init test-grok-config
        grok_config_merge "$2" "$3" false
        printf "STATUS=%s\nREASON=%s\n" "$GROK_CONFIG_STATUS" "$GROK_CONFIG_REASON" > "$4"
    ' _ "$LIB" "$FIX/f01/profile.json" "$C/grok/config.toml" "$C/vars" > "$C/out" 2>&1
echo $? > "$C/rc"
check "b6 perl fail: exit 0, status error-render, reason non-empty, zero leaked tmpd" "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = error-render ] && [ -n \"\$(var REASON)\" ] && [ -z \"\$(ls -A '$C/mytmp')\" ]"

# --- NB3 regression: read-only target succeeds & unwritable dir clean --------
setup_case nb3-readonly
mkdir -p "$C/grok"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
chmod 444 "$C/grok/config.toml"
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2> "$C/err"
check "nb3 readonly target: status updated, bytes match, no stderr, no temp files" "[ \"\$(var STATUS)\" = updated ] && cmp -s '$C/grok/config.toml' '$FIX/f02/expected.toml' && [ ! -s '$C/err' ] && [ \"\$(others '$C/grok')\" = 0 ]"
chmod 644 "$C/grok/config.toml"
setup_case nb3-unwritable-dir
mkdir -p "$C/grok"
cp "$FIX/f02/config.toml" "$C/grok/config.toml"
chmod 555 "$C/grok"
lib_run grok_config_merge "$FIX/f02/profile.json" "$C/grok/config.toml" false > "$C/out" 2> "$C/err"
chmod 755 "$C/grok"
check "nb3 unwritable dir: error-write, no raw stderr, no spurious .bak" "[ \"\$(var STATUS)\" = error-write ] && [ -n \"\$(var REASON)\" ] && [ ! -s '$C/err' ] && [ \"\$(baks '$C/grok')\" = 0 ]"

# --- NB4 & NB5 regression: invalid TOML 1.0 & Unicode escapes rejected -------
setup_case nb4-nb5-invalid
printf '{"grok":{"config":{"models":{"default":"x"}}}}\n' > "$C/profile.json"
for badcase in \
    'mismatched-arr|a = [1, 2}' \
    'mismatched-tbl|a = {k = 1]' \
    'garbage-arr|a = [@@@ === broken]' \
    'bad-bare|a = 123garbage' \
    'leading-zero|a = 01' \
    'bad-escape|a = "\q"' \
    'surrogate-key|"\uD800" = "y"' \
    'surrogate-val|a = "\uD800"' \
    'unicode-overflow|"\U00110000" = "y"' \
    'key-then-table|a = 1\n[a]\nb = 2' \
    'dotted-then-table|[a]\nb.c = 1\n[a.b]\nd = 2' \
    'table-then-array|[a]\nx = 1\n[[a]]\ny = 2'; do
    bname="${badcase%%|*}"
    btext="${badcase#*|}"
    printf '%b\n' "$btext" > "$C/$bname.toml"
    lib_run grok_config_render "$C/profile.json" "$C/$bname.toml" "$C/$bname.out.toml" > "$C/out" 2> "$C/err"
    check "nb4/nb5 $bname: rejected as error-corrupt with no stderr" "grep -qxF 'STATUS: error-corrupt' '$C/out' && [ ! -s '$C/err' ] && [ ! -e '$C/$bname.out.toml' ]"
done

# --- NB6 regression: trailing slash in GROK_HOME has no double slash ---------
script_home nb6-slash
use_fixture f01
env -u AITOOLS_USER_REPO_PATH \
    HOME="$C/home" GROK_HOME="$C/grok/" PATH="$C/bin:$PATH" \
    AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
    "$TB" "$CURSOR_SCRIPT" < /dev/null > "$C/out" 2>&1
echo $? > "$C/rc"
check "nb6 trailing slash: exit 0 and no //config.toml in log" "[ \"\$(cat '$C/rc')\" = 0 ] && ! perl -pe 's/\e\[[0-9;]*m//g' '$C/logs/deploy.log' | grep -F '//config.toml' >/dev/null"

# --- generic toml_config_render / toml_config_merge (Me7bd-013 Batch 2) ------
# 1. Custom dotted PROFILE_KEY (codex.config)
setup_case toml-codex-key
mkdir -p "$C/codex"
printf '{"codex":{"config":{"model":"gpt-5.4","features":{"fast":true}}}}\n' > "$C/profile.json"
lib_run toml_config_merge "$C/profile.json" "$C/codex/config.toml" false "codex.config" "" "codex config" > "$C/out" 2>&1
echo $? > "$C/rc"
check "toml codex.config: exit 0, TOML_CONFIG_STATUS=created, expected keys written" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = created ] && grep -qxF 'model = \"gpt-5.4\"' '$C/codex/config.toml' && grep -qxF 'fast = true' '$C/codex/config.toml'"
check "toml codex.config: custom LOG_LABEL logged to deploy.log" \
    "grep -F 'codex config: STATUS: created' '$C/logs/deploy.log' >/dev/null"

# 2. DEFAULTS_JSON with empty PROFILE_PATH
setup_case toml-defaults-empty-profile
mkdir -p "$C/codex"
DEFAULTS_CODEX='{"approval_policy":"on-request","features":{"fast":false,"sandbox":"workspace-write"}}'
lib_run toml_config_merge "" "$C/codex/config.toml" false "codex.config" "$DEFAULTS_CODEX" "codex config" > "$C/out" 2>&1
echo $? > "$C/rc"
check "toml defaults + empty profile: created from DEFAULTS_JSON" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = created ] && grep -qxF 'approval_policy = \"on-request\"' '$C/codex/config.toml' && grep -qxF 'sandbox = \"workspace-write\"' '$C/codex/config.toml'"

# 3. DEFAULTS_JSON with missing PROFILE_PATH file
setup_case toml-defaults-missing-profile
mkdir -p "$C/codex"
lib_run toml_config_merge "$C/does-not-exist/profile.json" "$C/codex/config.toml" false "codex.config" "$DEFAULTS_CODEX" "codex config" > "$C/out" 2>&1
echo $? > "$C/rc"
check "toml defaults + missing profile file: created from DEFAULTS_JSON" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = created ] && grep -qxF 'approval_policy = \"on-request\"' '$C/codex/config.toml'"

# 4. DEFAULTS_JSON when profile.json lacks PROFILE_KEY
setup_case toml-defaults-missing-key
mkdir -p "$C/codex"
printf '{"grok":{"config":{"models":{"default":"x"}}}}\n' > "$C/profile.json"
lib_run toml_config_merge "$C/profile.json" "$C/codex/config.toml" false "codex.config" "$DEFAULTS_CODEX" "codex config" > "$C/out" 2>&1
echo $? > "$C/rc"
check "toml defaults + profile lacking codex.config: created from DEFAULTS_JSON" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = created ] && grep -qxF 'fast = false' '$C/codex/config.toml' && ! grep -F 'models' '$C/codex/config.toml' >/dev/null"

# 5. DEFAULTS_JSON deep-merged BEFORE profile.json's PROFILE_KEY (profile overrides overlapping leaves, keeps siblings)
setup_case toml-defaults-override
mkdir -p "$C/codex"
printf '{"codex":{"config":{"model":"gpt-5.4","features":{"fast":true}}}}\n' > "$C/profile.json"
lib_run toml_config_merge "$C/profile.json" "$C/codex/config.toml" false "codex.config" "$DEFAULTS_CODEX" "codex config" > "$C/out" 2>&1
echo $? > "$C/rc"
check "toml defaults + profile override: profile overrides fast=true & adds model while keeping default siblings" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && [ \"\$(var STATUS)\" = created ] && grep -qxF 'approval_policy = \"on-request\"' '$C/codex/config.toml' && grep -qxF 'model = \"gpt-5.4\"' '$C/codex/config.toml' && grep -qxF 'fast = true' '$C/codex/config.toml' && grep -qxF 'sandbox = \"workspace-write\"' '$C/codex/config.toml'"

# 6. Idempotent re-run preserves mtime and backup count
touch -t 202001010000 "$C/codex/config.toml"
M_CODEX=$(mtime "$C/codex/config.toml")
lib_run toml_config_merge "$C/profile.json" "$C/codex/config.toml" false "codex.config" "$DEFAULTS_CODEX" "codex config" > "$C/out" 2>&1
check "toml idempotent re-run: status unchanged, mtime & backup count preserved" \
    "[ \"\$(var STATUS)\" = unchanged ] && [ \"\$(mtime '$C/codex/config.toml')\" = '$M_CODEX' ] && [ \"\$(baks '$C/codex')\" = 0 ]"

# 7. Backup + rollback on validation failure
setup_case toml-rollback
mkdir -p "$C/codex"
printf 'model = "old-model"\n' > "$C/codex/config.toml"
cp "$C/codex/config.toml" "$C/orig.toml"
printf '{"codex":{"config":{"model":"gpt-5.4"}}}\n' > "$C/profile.json"
AITOOLS_TEST_TOML_RENDER_BROKEN=1 lib_run toml_config_merge "$C/profile.json" "$C/codex/config.toml" false "codex.config" "" "codex config" > "$C/out" 2>&1
check "toml validation rollback: status error-validate, backup created, original bytes restored, zero temp files" \
    "[ \"\$(var STATUS)\" = error-validate ] && cmp -s '$C/codex/config.toml' '$C/orig.toml' && [ \"\$(baks '$C/codex')\" = 1 ] && [ \"\$(others '$C/codex')\" = 0 ]"

# 8. Invalid DEFAULTS_JSON -> error-profile without writing target
setup_case toml-bad-defaults
mkdir -p "$C/codex"
lib_run toml_config_render "" "$C/codex/config.toml" "$C/merged.toml" "codex.config" "{not-json" > "$C/out" 2> "$C/err"
check "toml bad defaults JSON: error-profile, nothing written" \
    "grep -qxF 'STATUS: error-profile' '$C/out' && [ ! -e '$C/merged.toml' ]"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
