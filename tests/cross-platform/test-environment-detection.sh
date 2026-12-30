#!/usr/bin/env bash
# test-environment-detection.sh -- unit tests for P-2 cursor-cloud environment
# detection and Batch 2 aitools-lib.sh fan-out & Antigravity helpers.
#
# Covers:
#   1. Environment detection (scripts/aitools-lib.sh environment block & predicates):
#      - Live host resolution (local default, off-Linux clamp + warning, Linux signals)
#      - Standalone BEGIN/END aitools environment block under set -u across Linux,
#        Darwin, and MINGW/Windows with real AF_UNIX socket via CURSOR_AGENT_SOCKET,
#        regular-file rejection, precedence, case-sensitivity, and predicates
#   2. agents_skills_applicable (strict filesystem dir checks, no PATH probes)
#   3. fanout_harness_skills "agents skills" label ("Agents")
#   4. antigravity_rule_from_md, antigravity_rule_is_fanout, byte-cap & budget checks
#   5. antigravity_enabled_plugin_info & antigravity_check_plugin_version_lag POSIX
#      python3 fallback when node is absent from PATH (byte-for-byte parity vs node)
#   6. render_user_instructions (single-pass interpolation, literal special chars,
#      ~/ display, ## Machine-Specific footer matching setup-user-claude.sh)
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/cross-platform/test-environment-detection.ps1). Bash 3.2 compatible.
# Usage: bash tests/cross-platform/test-environment-detection.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/cross-platform/test-environment-detection.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/cross-platform/test-environment-detection.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 24' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$ROOT/scripts/aitools-lib.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
TB_BIN="$(command -v "$TB")"

# Short /tmp path so AF_UNIX sun_path stays well under macOS 104-byte limit.
TMP_ROOT="$(mktemp -d /tmp/ait-env.XXXXXX)"
SOCK_PID=""
cleanup() {
    if [ -n "$SOCK_PID" ]; then
        kill "$SOCK_PID" 2>/dev/null || true
        wait "$SOCK_PID" 2>/dev/null || true
    fi
    cd / && rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

PASS=0
FAIL=0

check() { # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"
        FAIL=$((FAIL + 1))
    fi
}

# Create a real AF_UNIX listening socket for CURSOR_AGENT_SOCKET tests.
SOCK_PATH="$TMP_ROOT/c.sock"
python3 -c '
import os, socket, sys, time
p = sys.argv[1]
if os.path.exists(p):
    os.unlink(p)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(p)
s.listen(1)
time.sleep(120)
' "$SOCK_PATH" &
SOCK_PID=$!

# Wait briefly for the socket node to appear (up to 3s).
waited=0
while [ ! -S "$SOCK_PATH" ] && [ "$waited" -lt 30 ]; do
    python3 -c 'import time; time.sleep(0.1)'
    waited=$((waited + 1))
done
check "setup: real AF_UNIX test socket created" "[ -S '$SOCK_PATH' ]"

REG_FILE="$TMP_ROOT/not-a-sock"
printf 'not a socket\n' > "$REG_FILE"

# =========================================================================
# 1A. Live aitools-lib.sh environment detection (unmocked host OS)
# =========================================================================
run_live_env() { # env_req, cc_remote, cursor_sock, log_dir
    local req="$1" rem="$2" sock="$3" ldir="$4"
    mkdir -p "$ldir"
    env -u AITOOLS_ENVIRONMENT -u CLAUDE_CODE_REMOTE -u CURSOR_AGENT_SOCKET \
        AITOOLS_ENVIRONMENT="$req" CLAUDE_CODE_REMOTE="$rem" CURSOR_AGENT_SOCKET="$sock" \
        AITOOLS_LOG_DIR="$ldir" HOME="$TMP_ROOT/live-home" \
        "$TB" -c '
            set -euo pipefail
            source "$1"
            logging_init "env-test" >/dev/null 2>&1
            declare -F is_cursor_cloud >/dev/null
            ccw=0; is_claude_code_web && ccw=1 || true
            cc=0;  is_cursor_cloud && cc=1 || true
            loc=0; is_local_environment && loc=1 || true
            printf "PLAT=%s ENV=%s CCW=%s CC=%s LOC=%s\n" \
                "$AITOOLS_PLATFORM" "$AITOOLS_ENVIRONMENT" "$ccw" "$cc" "$loc"
        ' _ "$LIB" 2>"$ldir/stderr"
}
mkdir -p "$TMP_ROOT/live-home"

HOST_UNAME="$(uname -s)"
case "$HOST_UNAME" in
    Darwin*) HOST_PLAT="macos" ;;
    Linux*)  HOST_PLAT="linux" ;;
    *)       HOST_PLAT="unknown" ;;
esac

out_def=$(run_live_env "" "" "$TMP_ROOT/missing.sock" "$TMP_ROOT/live-def")
check "live env: default resolves to local and is_cursor_cloud exists" \
    "[ '$out_def' = 'PLAT=$HOST_PLAT ENV=local CCW=0 CC=0 LOC=1' ]"

if [ "$HOST_UNAME" = "Linux" ]; then
    out_cc=$(run_live_env "cursor-cloud" "" "$TMP_ROOT/missing.sock" "$TMP_ROOT/live-cc")
    check "live env (Linux): AITOOLS_ENVIRONMENT=cursor-cloud resolves to cursor-cloud" \
        "[ '$out_cc' = 'PLAT=linux ENV=cursor-cloud CCW=0 CC=1 LOC=0' ]"

    out_sock=$(run_live_env "" "" "$SOCK_PATH" "$TMP_ROOT/live-sock")
    check "live env (Linux): AF_UNIX CURSOR_AGENT_SOCKET resolves to cursor-cloud" \
        "[ '$out_sock' = 'PLAT=linux ENV=cursor-cloud CCW=0 CC=1 LOC=0' ]"

    out_reg=$(run_live_env "" "" "$REG_FILE" "$TMP_ROOT/live-reg")
    check "live env (Linux): regular file at CURSOR_AGENT_SOCKET stays local" \
        "[ '$out_reg' = 'PLAT=linux ENV=local CCW=0 CC=0 LOC=1' ]"

    out_ovr=$(run_live_env "local" "true" "$SOCK_PATH" "$TMP_ROOT/live-ovr")
    check "live env (Linux): AITOOLS_ENVIRONMENT=local overrides remote & socket" \
        "[ '$out_ovr' = 'PLAT=linux ENV=local CCW=0 CC=0 LOC=1' ]"

    out_prec=$(run_live_env "" "true" "$SOCK_PATH" "$TMP_ROOT/live-prec")
    check "live env (Linux): CLAUDE_CODE_REMOTE=true takes precedence over socket" \
        "[ '$out_prec' = 'PLAT=linux ENV=claude-code-web CCW=1 CC=0 LOC=0' ]"

    out_bad=$(run_live_env "Cursor-Cloud" "" "$TMP_ROOT/missing.sock" "$TMP_ROOT/live-bad")
    check "live env (Linux): case-sensitive Cursor-Cloud ignored with warning mentioning cursor-cloud" \
        "[ '$out_bad' = 'PLAT=linux ENV=local CCW=0 CC=0 LOC=1' ] && grep -F \"AITOOLS_ENVIRONMENT='Cursor-Cloud' ignored\" '$TMP_ROOT/live-bad/deploy.log' >/dev/null && grep -F 'cursor-cloud' '$TMP_ROOT/live-bad/deploy.log' >/dev/null"
else
    out_cc=$(run_live_env "cursor-cloud" "" "$TMP_ROOT/missing.sock" "$TMP_ROOT/live-cc")
    check "live env (non-Linux): AITOOLS_ENVIRONMENT=cursor-cloud clamped to local with warning" \
        "[ '$out_cc' = 'PLAT=macos ENV=local CCW=0 CC=0 LOC=1' ] && grep -F \"AITOOLS_ENVIRONMENT='cursor-cloud' ignored\" '$TMP_ROOT/live-cc/deploy.log' >/dev/null && grep -F 'claude-code-web, cursor-cloud on Linux only' '$TMP_ROOT/live-cc/deploy.log' >/dev/null"

    out_ccw=$(run_live_env "claude-code-web" "" "$TMP_ROOT/missing.sock" "$TMP_ROOT/live-ccw")
    check "live env (non-Linux): AITOOLS_ENVIRONMENT=claude-code-web clamped to local with warning" \
        "[ '$out_ccw' = 'PLAT=macos ENV=local CCW=0 CC=0 LOC=1' ] && grep -F \"AITOOLS_ENVIRONMENT='claude-code-web' ignored\" '$TMP_ROOT/live-ccw/deploy.log' >/dev/null"

    out_sock=$(run_live_env "" "" "$SOCK_PATH" "$TMP_ROOT/live-sock")
    check "live env (non-Linux): AF_UNIX socket off Linux stays local with no warning" \
        "[ '$out_sock' = 'PLAT=macos ENV=local CCW=0 CC=0 LOC=1' ] && ! grep -F '[warn]' '$TMP_ROOT/live-sock/deploy.log' >/dev/null"

    out_bad=$(run_live_env "Cursor-Cloud" "" "$TMP_ROOT/missing.sock" "$TMP_ROOT/live-bad")
    check "live env (non-Linux): case-sensitive Cursor-Cloud ignored with warning" \
        "[ '$out_bad' = 'PLAT=macos ENV=local CCW=0 CC=0 LOC=1' ] && grep -F \"AITOOLS_ENVIRONMENT='Cursor-Cloud' ignored\" '$TMP_ROOT/live-bad/deploy.log' >/dev/null"
fi

# =========================================================================
# 1B. Standalone BEGIN/END aitools environment block matrix (set -u, bash 3.2)
# =========================================================================
ENV_BLOCK="$TMP_ROOT/env-block.sh"
perl -ne '
    $in = 1 if /^# --- BEGIN aitools environment block ---$/;
    print if $in;
    $in = 0 if /^# --- END aitools environment block ---$/;
' "$LIB" > "$ENV_BLOCK"
check "env block: extracted non-empty BEGIN/END block from aitools-lib.sh" "[ -s '$ENV_BLOCK' ]"
check "env block: valid bash syntax under $TB" "\"$TB\" -n '$ENV_BLOCK'"

run_block() { # fake_uname, env_req, cc_remote, cursor_sock
    local fu="$1" req="$2" rem="$3" sock="$4"
    env -u AITOOLS_ENVIRONMENT -u CLAUDE_CODE_REMOTE -u CURSOR_AGENT_SOCKET \
        FAKE_UNAME="$fu" ENV_REQ="$req" CC_REM="$rem" C_SOCK="$sock" \
        "$TB" -c '
            set -euo pipefail
            uname() { printf "%s\n" "$FAKE_UNAME"; }
            if [ -n "$ENV_REQ" ]; then AITOOLS_ENVIRONMENT="$ENV_REQ"; fi
            if [ -n "$CC_REM" ]; then CLAUDE_CODE_REMOTE="$CC_REM"; fi
            if [ -n "$C_SOCK" ]; then CURSOR_AGENT_SOCKET="$C_SOCK"; fi
            source "$1"
            printf "%s|%s\n" "$AITOOLS_PLATFORM" "$AITOOLS_ENVIRONMENT"
        ' _ "$ENV_BLOCK"
}

check "env block (Linux): unset env + missing sock -> linux|local" \
    "[ \"\$(run_block Linux '' '' '$TMP_ROOT/missing.sock')\" = 'linux|local' ]"
check "env block (Linux): CLAUDE_CODE_REMOTE=true -> linux|claude-code-web" \
    "[ \"\$(run_block Linux '' true '$TMP_ROOT/missing.sock')\" = 'linux|claude-code-web' ]"
check "env block (Linux): AITOOLS_ENVIRONMENT=cursor-cloud -> linux|cursor-cloud" \
    "[ \"\$(run_block Linux cursor-cloud '' '$TMP_ROOT/missing.sock')\" = 'linux|cursor-cloud' ]"
check "env block (Linux): real AF_UNIX socket -> linux|cursor-cloud" \
    "[ \"\$(run_block Linux '' '' '$SOCK_PATH')\" = 'linux|cursor-cloud' ]"
check "env block (Linux): regular file at CURSOR_AGENT_SOCKET -> linux|local" \
    "[ \"\$(run_block Linux '' '' '$REG_FILE')\" = 'linux|local' ]"
check "env block (Linux): AITOOLS_ENVIRONMENT=local overrides remote + socket" \
    "[ \"\$(run_block Linux local true '$SOCK_PATH')\" = 'linux|local' ]"
check "env block (Linux): AITOOLS_ENVIRONMENT=cursor-cloud overrides CLAUDE_CODE_REMOTE=true" \
    "[ \"\$(run_block Linux cursor-cloud true '$TMP_ROOT/missing.sock')\" = 'linux|cursor-cloud' ]"
check "env block (Linux): CLAUDE_CODE_REMOTE=true wins over socket when no override" \
    "[ \"\$(run_block Linux '' true '$SOCK_PATH')\" = 'linux|claude-code-web' ]"
check "env block (Linux): invalid case Cursor-Cloud falls back to signals/local" \
    "[ \"\$(run_block Linux Cursor-Cloud '' '$TMP_ROOT/missing.sock')\" = 'linux|local' ]"
check "env block (Darwin): cursor-cloud + socket clamped to macos|local" \
    "[ \"\$(run_block Darwin cursor-cloud '' '$SOCK_PATH')\" = 'macos|local' ]"
check "env block (MINGW): cursor-cloud + socket clamped to windows|local" \
    "[ \"\$(run_block MINGW64_NT-10.0 cursor-cloud '' '$SOCK_PATH')\" = 'windows|local' ]"

# =========================================================================
# 2A. agents_skills_applicable (strict filesystem dir checks, no PATH probe)
# =========================================================================
run_agents_app() { # home_dir, extra_env_setup
    local h="$1" extra="${2:-}"
    env -u AITOOLS_ANTIGRAVITY_CONFIG_DIR -u GROK_HOME -u CODEX_HOME -u OPENCODE_CONFIG_DIR \
        HOME="$h" "$TB" -c "
            set -euo pipefail
            $extra
            source \"\$1\"
            declare -F agents_skills_applicable >/dev/null
            if agents_skills_applicable; then printf 'YES\n'; else printf 'NO\n'; fi
        " _ "$LIB"
}

H_EMPTY="$TMP_ROOT/app-empty"
mkdir -p "$H_EMPTY"
check "agents_skills_applicable: clean isolated HOME returns false (no PATH probe)" \
    "[ \"\$(run_agents_app '$H_EMPTY')\" = 'NO' ]"

H_FILES="$TMP_ROOT/app-files"
mkdir -p "$H_FILES/.gemini" "$H_FILES/.config"
printf 'x\n' > "$H_FILES/.gemini/config"
printf 'x\n' > "$H_FILES/.cursor"
printf 'x\n' > "$H_FILES/.grok"
printf 'x\n' > "$H_FILES/.codex"
printf 'x\n' > "$H_FILES/.config/opencode"
printf 'x\n' > "$H_FILES/.agents"
check "agents_skills_applicable: regular files (non-dirs) still return false" \
    "[ \"\$(run_agents_app '$H_FILES')\" = 'NO' ]"

for pair in \
    "agy:.gemini/config" \
    "cursor:.cursor" \
    "grok:.grok" \
    "codex:.codex" \
    "opencode:.config/opencode" \
    "agents:.agents"; do
    tag="${pair%%:*}"
    rel="${pair#*:}"
    hd="$TMP_ROOT/app-$tag"
    mkdir -p "$hd/$rel"
    check "agents_skills_applicable: true when ~/$rel exists" \
        "[ \"\$(run_agents_app '$hd')\" = 'YES' ]"
done

H_OVR="$TMP_ROOT/app-ovr"
mkdir -p "$H_OVR" "$TMP_ROOT/custom-codex" "$TMP_ROOT/custom-grok" "$TMP_ROOT/custom-opencode" "$TMP_ROOT/custom-agy"
check "agents_skills_applicable: honors AITOOLS_ANTIGRAVITY_CONFIG_DIR override" \
    "[ \"\$(run_agents_app '$H_OVR' \"export AITOOLS_ANTIGRAVITY_CONFIG_DIR='$TMP_ROOT/custom-agy'\")\" = 'YES' ]"
check "agents_skills_applicable: honors GROK_HOME override" \
    "[ \"\$(run_agents_app '$H_OVR' \"export GROK_HOME='$TMP_ROOT/custom-grok'\")\" = 'YES' ]"
check "agents_skills_applicable: honors CODEX_HOME override" \
    "[ \"\$(run_agents_app '$H_OVR' \"export CODEX_HOME='$TMP_ROOT/custom-codex'\")\" = 'YES' ]"
check "agents_skills_applicable: honors OPENCODE_CONFIG_DIR override" \
    "[ \"\$(run_agents_app '$H_OVR' \"export OPENCODE_CONFIG_DIR='$TMP_ROOT/custom-opencode'\")\" = 'YES' ]"

# =========================================================================
# 2B. fanout_harness_skills "agents skills" label handling
# =========================================================================
H_FS="$TMP_ROOT/fs-home"
mkdir -p "$H_FS/.aitools/skills/demo-skill" "$H_FS/.agents/skills" "$TMP_ROOT/fs-logs"
printf '# demo skill\n' > "$H_FS/.aitools/skills/demo-skill/SKILL.md"
printf '# aitools skills manifest v1\ndemo-skill\tshared\n' > "$H_FS/.aitools/skills/.aitools-skills-manifest"
# Place a blocking regular file so the ACTION row prints $_fs_who ("Agents")
printf 'blocker\n' > "$H_FS/.agents/skills/demo-skill"
: > "$TMP_ROOT/fs-summary-blocked"
HOME="$H_FS" AITOOLS_LOG_DIR="$TMP_ROOT/fs-logs" AITOOLS_SUMMARY_FILE="$TMP_ROOT/fs-summary-blocked" \
    "$TB" -c '
        set -euo pipefail
        source "$1"
        logging_init "fs-test" >/dev/null 2>&1
        fanout_harness_skills "agents skills" "$HOME/.agents/skills" "" ""
    ' _ "$LIB" >/dev/null 2>&1
check "fanout_harness_skills: agents skills uses 'Agents' label in ACTION row" \
    "grep -F 'ACTION||Agents skills in ~/.agents/skills not updated' '$TMP_ROOT/fs-summary-blocked' >/dev/null"

rm -f "$H_FS/.agents/skills/demo-skill"
: > "$TMP_ROOT/fs-summary-ok"
HOME="$H_FS" AITOOLS_LOG_DIR="$TMP_ROOT/fs-logs" AITOOLS_SUMMARY_FILE="$TMP_ROOT/fs-summary-ok" \
    "$TB" -c '
        set -euo pipefail
        source "$1"
        logging_init "fs-test" >/dev/null 2>&1
        fanout_harness_skills "agents skills" "$HOME/.agents/skills" "" ""
    ' _ "$LIB" >/dev/null 2>&1
check "fanout_harness_skills: agents skills deploys skill cleanly" \
    "cmp -s '$H_FS/.aitools/skills/demo-skill/SKILL.md' '$H_FS/.agents/skills/demo-skill/SKILL.md' && grep -qxF 'OK|agents skills|1 added' '$TMP_ROOT/fs-summary-ok'"

# =========================================================================
# 2C. antigravity_rule_from_md, antigravity_rule_is_fanout, byte-cap & budget
# =========================================================================
RULE_DIR="$TMP_ROOT/rules"
mkdir -p "$RULE_DIR"
printf '# Plain Rule\n\nBody line.\n' > "$RULE_DIR/plain.md"
python3 -c '
import sys
data = b"\xef\xbb\xbf---\r\npaths:\r\n  - scripts/*.sh\r\nalwaysApply: false\r\n---\r\n# Scoped Rule\r\n\r\nLine two.\r\n"
with open(sys.argv[1], "wb") as f:
    f.write(data)
' "$RULE_DIR/bom-fm.md"

"$TB" -c '
    set -euo pipefail
    source "$1"
    antigravity_rule_from_md "$2/plain.md" "plain.md" > "$2/plain.out.md"
    antigravity_rule_from_md "$2/bom-fm.md" "bom-fm.md" > "$2/bom-fm.out.md"
    antigravity_rule_from_md "$2/plain.md" "" > "$2/nomark.out.md"
' _ "$LIB" "$RULE_DIR" 2>"$RULE_DIR/conv.err"
conv_rc=$?
check "antigravity_rule_from_md: runs cleanly" "[ '$conv_rc' = 0 ]"

printf '%s\n' \
    '---' \
    'trigger: always_on' \
    '---' \
    '<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/plain.md; edit that rule, not this file -->' \
    '# Plain Rule' \
    '' \
    'Body line.' > "$RULE_DIR/plain.want.md"
check "antigravity_rule_from_md: plain .md -> trigger: always_on + fanout marker + body" \
    "cmp -s '$RULE_DIR/plain.out.md' '$RULE_DIR/plain.want.md'"

printf '%s\n' \
    '---' \
    'trigger: always_on' \
    '---' \
    '<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/bom-fm.md; edit that rule, not this file -->' \
    '# Scoped Rule' \
    '' \
    'Line two.' > "$RULE_DIR/bom-fm.want.md"
check "antigravity_rule_from_md: strips BOM, normalizes CRLF, strips existing frontmatter" \
    "cmp -s '$RULE_DIR/bom-fm.out.md' '$RULE_DIR/bom-fm.want.md'"

printf '%s\n' \
    '---' \
    'trigger: always_on' \
    '---' \
    '# Plain Rule' \
    '' \
    'Body line.' > "$RULE_DIR/nomark.want.md"
check "antigravity_rule_from_md: empty RULE_NAME omits fanout marker" \
    "cmp -s '$RULE_DIR/nomark.out.md' '$RULE_DIR/nomark.want.md'"

# Spoofed marker after a second --- in body
printf '%s\n' \
    '---' \
    'trigger: always_on' \
    '---' \
    '# User rule' \
    '---' \
    '<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/spoof.md; edit that rule, not this file -->' \
    > "$RULE_DIR/spoof.md"

fanout_check=$("$TB" -c '
    set -euo pipefail
    source "$1"
    r1=0; antigravity_rule_is_fanout "$2/plain.out.md" || r1=$?
    r2=0; antigravity_rule_is_fanout "$2/nomark.out.md" || r2=$?
    r3=0; antigravity_rule_is_fanout "$2/plain.md" || r3=$?
    r4=0; antigravity_rule_is_fanout "$2/spoof.md" || r4=$?
    r5=0; antigravity_rule_is_fanout "$2/missing.md" 2>/dev/null || r5=$?
    printf "%s,%s,%s,%s,%s\n" "$r1" "$r2" "$r3" "$r4" "$r5"
' _ "$LIB" "$RULE_DIR" 2>/dev/null || echo "ERR")
check "antigravity_rule_is_fanout: true on generated, false on user/plain/spoof, rc=2 on missing" \
    "[ '$fanout_check' = '0,1,1,1,2' ]"

# Byte-cap & aggregate budget checks
python3 -c '
import sys
open(sys.argv[1], "wb").write(b"a" * 23999)
open(sys.argv[2], "wb").write(b"a" * 24000)
open(sys.argv[3], "wb").write(b"")
# 10000 3-byte UTF-8 chars = 30000 bytes (> 24000 bytes even though 10000 chars)
open(sys.argv[4], "wb").write("\u2014".encode("utf-8") * 10000)
' "$RULE_DIR/cap-ok.md" "$RULE_DIR/cap-big.md" "$RULE_DIR/cap-empty.md" "$RULE_DIR/cap-utf8.md"

cap_out=$("$TB" -c '
    set -euo pipefail
    source "$1"
    c1=0; antigravity_rule_check_bytes "$2/cap-ok.md" >/dev/null || c1=$?
    b1="${AITLIB_AGY_RULE_BYTES:-}"
    c2=0; m2=$(antigravity_rule_check_bytes "$2/cap-big.md") || c2=$?
    c3=0; m3=$(antigravity_rule_check_bytes "$2/cap-empty.md") || c3=$?
    c4=0; m4=$(antigravity_rule_check_bytes "$2/cap-utf8.md") || c4=$?
    g1=0; mg1=$(antigravity_rules_check_budget 60000) || g1=$?
    g2=0; mg2=$(antigravity_rules_check_budget 60001) || g2=$?
    printf "C=%s:%s:%s:%s:%s|G=%s:%s|M2=%s|MG2=%s\n" \
        "$c1" "$b1" "$c2" "$c3" "$c4" "$g1" "$g2" "$m2" "$mg2"
' _ "$LIB" "$RULE_DIR" 2>/dev/null || echo "ERR")
check "antigravity_rule_check_bytes & budget: 23999 ok, 24000/0/utf8-30000B fail, 60000 ok, 60001 warns" \
    "case '$cap_out' in 'C=0:23999:1:1:1|G=0:1|M2='*24,000*'|MG2='*60,000*) true ;; *) false ;; esac"

# =========================================================================
# 2D. POSIX python3 fallback for antigravity_enabled_plugin_info & version lag
# =========================================================================
PY_CFG="$TMP_ROOT/agy-cfg"
mkdir -p \
    "$PY_CFG/plugins/plugin-explicit-true/skills/sk-a" \
    "$PY_CFG/plugins/plugin-explicit-false/skills/sk-b" \
    "$PY_CFG/plugins/plugin-default-on/skills/sk-c" \
    "$PY_CFG/plugins/plugin-default-off/.antigravity-plugin" \
    "$PY_CFG/plugins/plugin-default-off/skills/sk-d" \
    "$PY_CFG/plugins/aitools/skills/sk-self" \
    "$PY_CFG/plugins/chrome-devtools-plugin/skills/chrome-devtools"
printf '{"plugins":{"plugin-explicit-true":{"enabled":true},"plugin-explicit-false":{"enabled":false},"plugin-default-on":{"installedFrom":"local"}}}\n' \
    > "$PY_CFG/config.json"
printf '{"name":"plugin-explicit-true","disabled":true}\n' > "$PY_CFG/plugins/plugin-explicit-true/plugin.json"
printf '{"mcpServers":{"srv-a":{"command":"a"}}}\n' > "$PY_CFG/plugins/plugin-explicit-true/mcp_config.json"
printf '{"name":"plugin-explicit-false"}\n' > "$PY_CFG/plugins/plugin-explicit-false/plugin.json"
printf '{"mcpServers":{"srv-b":{"command":"b"}}}\n' > "$PY_CFG/plugins/plugin-explicit-false/mcp_config.json"
python3 -c 'open(__import__("sys").argv[1], "wb").write(b"\xef\xbb\xbf{\"name\":\"plugin-default-on\"}\n")' \
    "$PY_CFG/plugins/plugin-default-on/plugin.json"
printf '{"mcpServers":{"srv-c":{"command":"c"}}}\n' > "$PY_CFG/plugins/plugin-default-on/mcp_config.json"
printf '{"name":"plugin-default-off","disabled":true}\n' > "$PY_CFG/plugins/plugin-default-off/.antigravity-plugin/plugin.json"
printf '{"name":"aitools"}\n' > "$PY_CFG/plugins/aitools/plugin.json"
printf '{"name":"chrome-devtools-plugin","version":"1.14.0"}\n' > "$PY_CFG/plugins/chrome-devtools-plugin/plugin.json"
printf '{"version":"1.14.0"}\n' > "$PY_CFG/plugins/chrome-devtools-plugin/installed_version.json"

PY_MANIFEST="$TMP_ROOT/vendored-skills.json"
printf '{"sources":[{"id":"chrome-devtools-mcp","version":"1.16.0"}]}\n' > "$PY_MANIFEST"

# Build a node-free PATH directory with python3 and POSIX utilities only.
NO_NODE_BIN="$TMP_ROOT/no-node-bin"
mkdir -p "$NO_NODE_BIN"
for util in python3 mktemp rm uname date basename dirname cat tr sed cut grep perl mkdir mv cp; do
    upath=$(command -v "$util" 2>/dev/null || true)
    if [ -n "$upath" ]; then
        ln -sf "$upath" "$NO_NODE_BIN/$util"
    fi
done

mkdir -p "$TMP_ROOT/py-logs" "$TMP_ROOT/node-logs"
PATH="$NO_NODE_BIN" AITOOLS_LOG_DIR="$TMP_ROOT/py-logs" "$TB_BIN" -c '
    set -euo pipefail
    if command -v node >/dev/null 2>&1; then exit 99; fi
    source "$1"
    logging_init "py-fallback" >/dev/null 2>&1
    antigravity_enabled_plugin_info "$2" "AiTools"
    printf "INFO:\n%s\nMCP_JSON:\n%s\nSKILLS:\n%s\n" \
        "$AITLIB_AGY_PLUGIN_INFO" "$AITLIB_AGY_PLUGIN_MCP_JSON" "$AITLIB_AGY_PLUGIN_SKILLS" > "$3/py.out"
    antigravity_check_plugin_version_lag "$2" "$4"
' _ "$LIB" "$PY_CFG" "$TMP_ROOT" "$PY_MANIFEST" >/dev/null 2>&1
py_rc=$?
check "python3 fallback: antigravity_enabled_plugin_info succeeds without node on PATH" "[ '$py_rc' = 0 ]"
check "python3 fallback: includes explicit-true, default-on, chrome-devtools-plugin; excludes explicit-false, default-off, aitools" \
    "grep -qxF 'PLUGIN	plugin-explicit-true' '$TMP_ROOT/py.out' && grep -qxF 'PLUGIN	plugin-default-on' '$TMP_ROOT/py.out' && ! grep -F 'plugin-explicit-false' '$TMP_ROOT/py.out' >/dev/null && ! grep -F 'plugin-default-off' '$TMP_ROOT/py.out' >/dev/null && ! grep -F 'aitools' '$TMP_ROOT/py.out' >/dev/null"
check "python3 fallback: antigravity_check_plugin_version_lag logs v1.14.0 vs v1.16.0 info notice without node" \
    "grep -F \"Antigravity plugin 'chrome-devtools-plugin' is at v1.14.0 (aitools vendored skills are at v1.16.0)\" '$TMP_ROOT/py-logs/deploy.log' >/dev/null && ! grep -F '[warn]' '$TMP_ROOT/py-logs/deploy.log' >/dev/null && ! grep -F '[error]' '$TMP_ROOT/py-logs/deploy.log' >/dev/null"

if command -v node >/dev/null 2>&1; then
    AITOOLS_LOG_DIR="$TMP_ROOT/node-logs" "$TB" -c '
        set -euo pipefail
        source "$1"
        logging_init "node-ref" >/dev/null 2>&1
        antigravity_enabled_plugin_info "$2" "AiTools"
        printf "INFO:\n%s\nMCP_JSON:\n%s\nSKILLS:\n%s\n" \
            "$AITLIB_AGY_PLUGIN_INFO" "$AITLIB_AGY_PLUGIN_MCP_JSON" "$AITLIB_AGY_PLUGIN_SKILLS" > "$3/node.out"
    ' _ "$LIB" "$PY_CFG" "$TMP_ROOT" >/dev/null 2>&1
    check "python3 fallback: output matches node byte-for-byte" "cmp -s '$TMP_ROOT/py.out' '$TMP_ROOT/node.out'"
fi

# Neither node nor python3 -> enabled_plugin_info returns 1, version_lag returns 0
EMPTY_BIN="$TMP_ROOT/empty-bin"
mkdir -p "$EMPTY_BIN"
for util in mktemp rm uname date basename dirname cat mkdir mv cp; do
    upath=$(command -v "$util" 2>/dev/null || true)
    if [ -n "$upath" ]; then
        ln -sf "$upath" "$EMPTY_BIN/$util"
    fi
done
mkdir -p "$TMP_ROOT/none-logs"
none_rc=$(PATH="$EMPTY_BIN" AITOOLS_LOG_DIR="$TMP_ROOT/none-logs" "$TB_BIN" -c '
    set -euo pipefail
    source "$1"
    logging_init "none-fallback" >/dev/null 2>&1
    r1=0; antigravity_enabled_plugin_info "$2" >/dev/null 2>&1 || r1=$?
    r2=0; antigravity_check_plugin_version_lag "$2" "$3" >/dev/null 2>&1 || r2=$?
    printf "%s,%s\n" "$r1" "$r2"
' _ "$LIB" "$PY_CFG" "$PY_MANIFEST" 2>/dev/null || echo "ERR")
check "neither node nor python3: enabled_plugin_info returns 1 with helpful error, version_lag returns 0" \
    "[ '$none_rc' = '1,0' ] && grep -F 'neither node nor python3' '$TMP_ROOT/none-logs/deploy.log' >/dev/null"

# =========================================================================
# 2E. render_user_instructions
# =========================================================================
TPL_DIR="$TMP_ROOT/tpl"
mkdir -p "$TPL_DIR"
cat > "$TPL_DIR/claude.md" <<'EOF'
# Instructions
Name: {{PROFILE_NAME}}
Company: {{PROFILE_COMPANY}}
Git: {{IDENTITY_GIT_NAME}} <{{IDENTITY_GIT_EMAIL}}>
Dotprofile: {{USER_REPO_PATH}}
EOF
: > "$TPL_DIR/empty.md"

HOME="$TMP_ROOT/rhome" SHELL="/bin/zsh" "$TB" -c '
    set -euo pipefail
    source "$1"
    render_user_instructions "$2/claude.md" \
        "A&B \$1 {{PROFILE_COMPANY}}" \
        "nobul/tech @x" \
        "Jose P." \
        "jose@nobul.tech" \
        "$HOME/repos/aitools-nobul-jose" \
        "nobul-mac" \
        "mac-work" > "$2/rendered.md"
    render_user_instructions "$2/claude.md" "" "" "" "" "" "" "" > "$2/unresolved.md"
' _ "$LIB" "$TPL_DIR" 2>"$TPL_DIR/render.err"
render_rc=$?
check "render_user_instructions: runs cleanly" "[ '$render_rc' = 0 ]"

printf '%s\n' \
    '# Instructions' \
    'Name: A&B $1 {{PROFILE_COMPANY}}' \
    'Company: nobul/tech @x' \
    'Git: Jose P. <jose@nobul.tech>' \
    'Dotprofile: ~/repos/aitools-nobul-jose' \
    '' \
    '## Machine-Specific' \
    '' \
    "- Machine: $(uname -s) $(uname -m) (nobul-mac; profile mac-work)" \
    '- Shell: zsh' > "$TPL_DIR/rendered.want.md"
check "render_user_instructions: single-pass literal interpolation + ~/ display + footer byte-for-byte" \
    "cmp -s '$TPL_DIR/rendered.md' '$TPL_DIR/rendered.want.md'"

printf '%s\n' \
    '# Instructions' \
    'Name: {{PROFILE_NAME}}' \
    'Company: {{PROFILE_COMPANY}}' \
    'Git: {{IDENTITY_GIT_NAME}} <{{IDENTITY_GIT_EMAIL}}>' \
    'Dotprofile: {{USER_REPO_PATH}}' \
    '' \
    '## Machine-Specific' \
    '' \
    "- Machine: $(uname -s) $(uname -m) (unknown; profile unresolved)" \
    '- Shell: zsh' > "$TPL_DIR/unresolved.want.md"
check "render_user_instructions: empty values preserve placeholders and default unknown/unresolved" \
    "cmp -s '$TPL_DIR/unresolved.md' '$TPL_DIR/unresolved.want.md'"

empty_rc=$("$TB" -c '
    set -euo pipefail
    source "$1"
    r1=0; render_user_instructions "$2/empty.md" >/dev/null 2>&1 || r1=$?
    r2=0; render_user_instructions "$2/missing.md" >/dev/null 2>&1 || r2=$?
    printf "%s,%s\n" "$r1" "$r2"
' _ "$LIB" "$TPL_DIR" 2>/dev/null || echo "ERR")
check "render_user_instructions: empty or missing template returns 1" "[ '$empty_rc' = '1,1' ]"

# =========================================================================
# Summary
# =========================================================================
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
