#!/usr/bin/env bash
# test-setup-python.sh -- isolated-HOME tests for scripts/setup-python.sh
# (runtime stable minor/major detection, interactive [u]/[i]/[s]/[x] menu,
# uninstall safety guard, --force/non-interactive, --dry-run, stderr hygiene,
# old-uv fallback, and sh/ps1 menu parity).
#
# Cases (every case runs in its own temp HOME, log dir, summary file,
# UV_PYTHON_BIN_DIR, and stubbed PATH -- never touches real HOME or uv):
#   fresh-install        0 managed Pythons -> installs latest stable 3.15
#                        (ignoring 3.16.0a2 prerelease and +freethreaded)
#   patch-upgrade-latest 3.15.2 installed, 3.15.3 available -> runs
#                        `uv python upgrade` with zero prompt
#   interactive-u        3.14.11 installed, 3.15.3 available, input `u` ->
#                        installs 3.15 --default --upgrade, verifies python3
#                        is 3.15, uninstalls 3.14, NO default [y/n] prompt
#   interactive-u-guard  input `u`, python3 stays on 3.14 -> MUST NOT run
#                        `uv python uninstall 3.14`; reports ERROR, exits 1
#   interactive-i-yes    input `i` then `y` -> installs 3.15 --default
#                        --upgrade, keeps 3.14 (no uninstall)
#   interactive-i-no     input `i` then `n` -> installs 3.15 --upgrade
#                        (NO --default), runs `uv python upgrade`, keeps 3.14
#   interactive-skip     input `s` -> stays on 3.14, runs `uv python upgrade`
#   interactive-abort    input `x` -> exits 2, runs no install/upgrade
#   interactive-reask    empty Enter + invalid tokens + `s` -> prints
#                        `please type one of u/i/s/x`, re-asks, exits 0
#   interactive-eof-main EOF at main menu -> safe default `s`, warns, exits 0
#   interactive-eof-def  `i` then EOF at [y/n] -> safe default `n`, warns
#   force-flag           AITOOLS_FORCE=1 on PTY -> no prompt, installs 3.15
#                        --default --upgrade, keeps 3.14
#   noninteractive-stdin closed non-TTY stdin -> no prompt, installs 3.15
#                        --default --upgrade, keeps 3.14
#   dry-run              --dry-run and AITOOLS_DRY_RUN=1 -> no prompt, no uv
#                        mutation, OK|python|dry-run: ...
#   stderr-isolation     stderr warnings on `uv python list --output-format
#                        json` and `python3 --version` never corrupt parsing
#   old-uv-fallback      uv lacking --upgrade and --output-format -> warns
#                        with ACTION and falls back cleanly
#   menu-parity          scripts/check-menu-parity.pl setup-python.{sh,ps1}
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/python/test-setup-python.ps1). bash 3.2 compatible.
# Usage: bash tests/python/test-setup-python.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/python/test-setup-python.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/python/test-setup-python.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 40' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-python.sh"
PS1_SCRIPT="$ROOT/scripts/setup-python.ps1"
PTY="$ROOT/tests/managed-files/pty-run.py"
TB="${AITOOLS_TEST_BASH:-bash}"
TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
SUITE_START=$(date +%s)

case "$(uname -s)" in
    Darwin) PLATFORM="macos" ;;
    *)      PLATFORM="linux" ;;
esac

HAVE_PTY=true
command -v python3 >/dev/null 2>&1 || HAVE_PTY=false
PYTHON3_REAL="$(command -v python3 2>/dev/null || true)"

PASS=0
FAIL=0
SKIP=0
C=""

check() { # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"; PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1))
        if [ -n "$C" ]; then
            if [ -f "$C/rc" ]; then
                printf '      | rc=%s\n' "$(cat "$C/rc")"
            fi
            if [ -f "$C/summary" ]; then
                printf '      | -- summary\n'
                perl -pe 's/\r//g; s/^/      | /' "$C/summary"
            fi
            if [ -f "$C/uv.calls" ]; then
                printf '      | -- uv.calls\n'
                perl -pe 's/\r//g; s/^/      | /' "$C/uv.calls"
            fi
            if [ -f "$C/out" ]; then
                printf '      | -- out\n'
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 25
            fi
        fi
    fi
}

has_row() { grep -Fx -- "$1" "$C/summary" >/dev/null 2>&1; }
has_row_prefix() { grep -F -- "$1" "$C/summary" >/dev/null 2>&1; }
has_call() { grep -F -- "$1" "$C/uv.calls" >/dev/null 2>&1; }
has_out() { perl -pe 's/\e\[[0-9;]*m//g; s/\r//g' "$C/out" | grep -F -- "$1" >/dev/null 2>&1; }
has_log() { grep -F -- "$1" "$C/logs/deploy.log" >/dev/null 2>&1; }

# Write a stub python3 shim into $1 ($UV_BIN_DIR/python3) printing "Python <ver>"
# Optional $3 = stderr warning line
write_py_shim() {
    local dest="$1" ver="$2" warn_err="${3:-}"
    mkdir -p "$(dirname "$dest")"
    cat > "$dest" <<EOF
#!/usr/bin/env bash
if [ -n "$warn_err" ]; then
    printf '%s\n' "$warn_err" >&2
fi
printf 'Python %s\n' "$ver"
exit 0
EOF
    chmod +x "$dest"
}

# Build a stateful stub `uv` in $C/bin/uv controlled by env vars:
#   STUB_UV_JSON_FILE        path to JSON printed by `uv python list ...`
#   STUB_UV_LIST_STDERR      optional warning printed to stderr during list
#   STUB_UV_OLD              "1" to omit --upgrade and --output-format from --help
#   STUB_UV_NO_SHIM_SWITCH   "1" to NOT update $UV_BIN_DIR/python3 on install --default
#   STUB_UV_PY_STDERR        optional warning emitted by created python3 shim
make_uv_stub() {
    local dest="$1"
    cat > "$dest" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_UV_LOG:-/dev/null}"
if [ "${1:-}" = "--version" ]; then
    if [ "${STUB_UV_OLD:-0}" = "1" ]; then
        printf 'uv 0.8.17\n'
    else
        printf 'uv 0.13.15\n'
    fi
    exit 0
fi
if [ "${1:-}" = "python" ]; then
    sub="${2:-}"
    shift 2
    case "$sub" in
        install)
            for a in "$@"; do
                if [ "$a" = "--help" ]; then
                    if [ "${STUB_UV_OLD:-0}" = "1" ]; then
                        printf 'Install Python versions\n  --default  Use as default\n'
                    else
                        printf 'Install Python versions\n  -U, --upgrade  Upgrade existing\n  --default  Use as default\n'
                    fi
                    exit 0
                fi
            done
            # Parse target minor and --default
            target=""
            is_default=0
            skip_next=0
            for a in "$@"; do
                if [ "$skip_next" -eq 1 ]; then skip_next=0; continue; fi
                case "$a" in
                    --preview-features) skip_next=1 ;;
                    --default) is_default=1 ;;
                    -*) ;;
                    *) [ -z "$target" ] && target="$a" ;;
                esac
            done
            ver="3.15.3"
            case "$target" in
                3.14*) ver="3.14.11" ;;
                3.15*) ver="3.15.3" ;;
                "")    ver="3.15.3" ;;
                *)     ver="${target}.0" ;;
            esac
            if [ "$is_default" -eq 1 ] && [ "${STUB_UV_NO_SHIM_SWITCH:-0}" != "1" ]; then
                mkdir -p "$UV_PYTHON_BIN_DIR"
                cat > "$UV_PYTHON_BIN_DIR/python3" <<PYEOF
#!/usr/bin/env bash
if [ -n "${STUB_UV_PY_STDERR:-}" ]; then
    printf '%s\n' "${STUB_UV_PY_STDERR:-}" >&2
fi
printf 'Python %s\n' "$ver"
exit 0
PYEOF
                chmod +x "$UV_PYTHON_BIN_DIR/python3"
            fi
            printf 'Installed Python %s\n' "$ver" >&2
            exit 0
            ;;
        upgrade)
            for a in "$@"; do
                if [ "$a" = "--help" ]; then
                    printf 'Upgrade Python versions\n'
                    exit 0
                fi
            done
            if [ -n "${STUB_UV_UPGRADE_VER:-}" ] && [ -d "${UV_PYTHON_BIN_DIR:-}" ]; then
                cat > "$UV_PYTHON_BIN_DIR/python3" <<PYEOF
#!/usr/bin/env bash
if [ -n "${STUB_UV_PY_STDERR:-}" ]; then
    printf '%s\n' "${STUB_UV_PY_STDERR:-}" >&2
fi
printf 'Python %s\n' "${STUB_UV_UPGRADE_VER}"
exit 0
PYEOF
                chmod +x "$UV_PYTHON_BIN_DIR/python3"
            fi
            printf 'Upgraded Python\n' >&2
            exit 0
            ;;
        uninstall)
            printf 'Uninstalled Python %s\n' "${1:-}" >&2
            exit 0
            ;;
        list)
            for a in "$@"; do
                if [ "$a" = "--help" ]; then
                    if [ "${STUB_UV_OLD:-0}" = "1" ]; then
                        printf 'List Python versions\n  --only-installed\n'
                    else
                        printf 'List Python versions\n  --only-installed\n  --output-format <OUTPUT_FORMAT>\n'
                    fi
                    exit 0
                fi
            done
            if [ -n "${STUB_UV_LIST_STDERR:-}" ]; then
                printf '%s\n' "$STUB_UV_LIST_STDERR" >&2
            fi
            if [ -n "${STUB_UV_JSON_FILE:-}" ] && [ -f "$STUB_UV_JSON_FILE" ]; then
                cat "$STUB_UV_JSON_FILE"
                exit 0
            fi
            printf '[]\n'
            exit 0
            ;;
    esac
fi
exit 0
EOF
    chmod +x "$dest"
}

# JSON catalog helpers
write_json_fresh() {
    cat > "$1" <<'EOF'
[
  {"key":"cpython-3.16.0a2-macos-aarch64-none","version":"3.16.0a2","version_parts":{"major":3,"minor":16,"patch":0},"path":null,"symlink":null,"url":"https://example.invalid/3.16.0a2","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.3+freethreaded-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3ft","os":"macos","variant":"freethreaded","implementation":"cpython"},
  {"key":"cpython-3.15.3-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-macos-aarch64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":null,"symlink":null,"url":"https://example.invalid/3.14.11","os":"macos","variant":"default","implementation":"cpython"}
]
EOF
}

write_json_315_patch() {
    local bindir="$2"
    cat > "$1" <<EOF
[
  {"key":"cpython-3.16.0a2-macos-aarch64-none","version":"3.16.0a2","version_parts":{"major":3,"minor":16,"patch":0},"path":null,"symlink":null,"url":"https://example.invalid/3.16.0a2","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.3-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.2-macos-aarch64-none","version":"3.15.2","version_parts":{"major":3,"minor":15,"patch":2},"path":"$bindir/python3","symlink":"$bindir/../share/uv/python/cpython-3.15.2-macos-aarch64-none/bin/python3.15","url":null,"os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.2-macos-aarch64-none","version":"3.15.2","version_parts":{"major":3,"minor":15,"patch":2},"path":"$bindir/../share/uv/python/cpython-3.15.2-macos-aarch64-none/bin/python3","symlink":null,"url":null,"os":"macos","variant":"default","implementation":"cpython"}
]
EOF
}

write_json_314_older() {
    local bindir="$2"
    cat > "$1" <<EOF
[
  {"key":"cpython-3.16.0a2-macos-aarch64-none","version":"3.16.0a2","version_parts":{"major":3,"minor":16,"patch":0},"path":null,"symlink":null,"url":"https://example.invalid/3.16.0a2","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.3+freethreaded-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3ft","os":"macos","variant":"freethreaded","implementation":"cpython"},
  {"key":"cpython-3.15.3-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-macos-aarch64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$bindir/python3","symlink":"$bindir/../share/uv/python/cpython-3.14.11-macos-aarch64-none/bin/python3.14","url":null,"os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-macos-aarch64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$bindir/python3.14","symlink":"$bindir/../share/uv/python/cpython-3.14.11-macos-aarch64-none/bin/python3.14","url":null,"os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-macos-aarch64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$bindir/../share/uv/python/cpython-3.14.11-macos-aarch64-none/bin/python3","symlink":null,"url":null,"os":"macos","variant":"default","implementation":"cpython"}
]
EOF
}

write_json_multi_minor_default_313() {
    local bindir="$2"
    cat > "$1" <<EOF
[
  {"key":"cpython-3.15.3-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-macos-aarch64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$bindir/python3.14","symlink":"$bindir/../share/uv/python/cpython-3.14.11-macos-aarch64-none/bin/python3.14","url":null,"os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-macos-aarch64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$bindir/../share/uv/python/cpython-3.14.11-macos-aarch64-none/bin/python3","symlink":null,"url":null,"os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.13.5-macos-aarch64-none","version":"3.13.5","version_parts":{"major":3,"minor":13,"patch":5},"path":"$bindir/python3","symlink":"$bindir/../share/uv/python/cpython-3.13.5-macos-aarch64-none/bin/python3.13","url":null,"os":"macos","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.13.5-macos-aarch64-none","version":"3.13.5","version_parts":{"major":3,"minor":13,"patch":5},"path":"$bindir/../share/uv/python/cpython-3.13.5-macos-aarch64-none/bin/python3","symlink":null,"url":null,"os":"macos","variant":"default","implementation":"cpython"}
]
EOF
}

write_json_315_no_default() {
    local bindir="$2"
    cat > "$1" <<EOF
[
  {"key":"cpython-3.15.3-macos-aarch64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":"$bindir/../share/uv/python/cpython-3.15.3-macos-aarch64-none/bin/python3","symlink":null,"url":null,"os":"macos","variant":"default","implementation":"cpython"}
]
EOF
}

init_case() {
    local name="$1"
    C="$TMP_ROOT/$name"
    mkdir -p "$C/home/.local/bin" "$C/logs" "$C/bin"
    : > "$C/summary"
    : > "$C/uv.calls"
    make_uv_stub "$C/bin/uv"
    CASE_FORCE=""
    CASE_DRY=""
    CASE_OLD="0"
    CASE_NO_SWITCH="0"
    CASE_LIST_STDERR=""
    CASE_PY_STDERR=""
    CASE_UPGRADE_VER=""
}

run_nonpty() {
    local run_path="$C/home/.local/bin:$C/bin:/usr/bin:/bin"
    local env_args=(
        "HOME=$C/home"
        "PATH=$run_path"
        "UV_PYTHON_BIN_DIR=$C/home/.local/bin"
        "AITOOLS_LOG_DIR=$C/logs"
        "AITOOLS_SUMMARY_FILE=$C/summary"
        "STUB_UV_LOG=$C/uv.calls"
        "STUB_UV_JSON_FILE=$C/list.json"
        "STUB_UV_OLD=$CASE_OLD"
        "STUB_UV_NO_SHIM_SWITCH=$CASE_NO_SWITCH"
        "STUB_UV_LIST_STDERR=$CASE_LIST_STDERR"
        "STUB_UV_PY_STDERR=$CASE_PY_STDERR"
        "STUB_UV_UPGRADE_VER=$CASE_UPGRADE_VER"
    )
    if [ -n "$CASE_FORCE" ]; then env_args+=("AITOOLS_FORCE=$CASE_FORCE"); fi
    if [ -n "$CASE_DRY" ]; then env_args+=("AITOOLS_DRY_RUN=$CASE_DRY"); fi
    env -i "${env_args[@]}" "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

run_pty() {
    local input="$1"
    shift
    local run_path="$C/home/.local/bin:$C/bin:/usr/bin:/bin"
    local env_args=(
        "HOME=$C/home"
        "PATH=$run_path"
        "TERM=xterm"
        "UV_PYTHON_BIN_DIR=$C/home/.local/bin"
        "AITOOLS_LOG_DIR=$C/logs"
        "AITOOLS_SUMMARY_FILE=$C/summary"
        "STUB_UV_LOG=$C/uv.calls"
        "STUB_UV_JSON_FILE=$C/list.json"
        "STUB_UV_OLD=$CASE_OLD"
        "STUB_UV_NO_SHIM_SWITCH=$CASE_NO_SWITCH"
        "STUB_UV_LIST_STDERR=$CASE_LIST_STDERR"
        "STUB_UV_PY_STDERR=$CASE_PY_STDERR"
        "STUB_UV_UPGRADE_VER=$CASE_UPGRADE_VER"
    )
    if [ -n "$CASE_FORCE" ]; then env_args+=("AITOOLS_FORCE=$CASE_FORCE"); fi
    if [ -n "$CASE_DRY" ]; then env_args+=("AITOOLS_DRY_RUN=$CASE_DRY"); fi
    env -i "${env_args[@]}" "$PYTHON3_REAL" "$PTY" --timeout 20 --input "$input" --log "$C/out" -- "$TB" "$SCRIPT" "$@" > /dev/null 2>&1
    echo $? > "$C/rc"
}

# --- 0. Syntax & menu parity -------------------------------------------------
check "setup-python.sh passes syntax check" "[ -f '$SCRIPT' ] && '$TB' -n '$SCRIPT'"
check "menu-parity: setup-python.sh and setup-python.ps1 match" "perl '$ROOT/scripts/check-menu-parity.pl' '$SCRIPT' '$PS1_SCRIPT' >/dev/null 2>&1"

# --- 1. Fresh install -> detects latest stable 3.15 (ignores 3.16.0a2 & ft) --
init_case "fresh-install"
write_json_fresh "$C/list.json"
run_nonpty
check "fresh-install: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "fresh-install: installs 3.15 --default --upgrade" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
check "fresh-install: does NOT install prerelease 3.16" "! has_call 'python install 3.16'"
check "fresh-install: does NOT hardcode 3.14" "! has_call 'python install 3.14'"
check "fresh-install: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

# --- 2. Already on latest minor (3.15.2 -> 3.15.3 patch upgrade, no prompt) --
init_case "patch-upgrade-latest"
write_json_315_patch "$C/list.json" "$C/home/.local/bin"
write_py_shim "$C/home/.local/bin/python3" "3.15.2"
CASE_UPGRADE_VER="3.15.3"
if $HAVE_PTY; then
    run_pty ""
else
    run_nonpty
fi
check "patch-upgrade-latest: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "patch-upgrade-latest: runs uv python upgrade" "has_call 'python upgrade'"
check "patch-upgrade-latest: zero interactive prompt" "! has_out 'choice [u/i/s/x]'"
check "patch-upgrade-latest: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

# --- 3-11. Interactive menu cases (require PTY) ------------------------------
if $HAVE_PTY; then
    # 3. [u] replace 3.14 -> 3.15, verify python3, uninstall 3.14, no [y/n]
    init_case "interactive-u"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty 'u\n'
    check "interactive-u: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-u: installs 3.15 --default --upgrade" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
    check "interactive-u: uninstalls 3.14 after verify" "has_call 'python uninstall 3.14'"
    check "interactive-u: NO default [y/n] prompt" "! has_out 'Set Python 3.15 as default? [y/n]'"
    check "interactive-u: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

    # 4. [u] safety guard: python3 fails to switch to 3.15 -> DO NOT uninstall 3.14
    init_case "interactive-u-guard"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    CASE_NO_SWITCH="1"
    run_pty 'u\n'
    check "interactive-u-guard: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
    check "interactive-u-guard: MUST NOT uninstall 3.14" "! has_call 'python uninstall'"
    check "interactive-u-guard: ERROR row recorded" "has_row_prefix 'ERROR|python|'"

    # 5. [i] + [y] -> installs 3.15 --default --upgrade, keeps 3.14
    init_case "interactive-i-yes"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty 'i\ny\n'
    check "interactive-i-yes: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-i-yes: asks lowercase [y/n] prompt" "has_out 'Set Python 3.15 as default? [y/n]:'"
    check "interactive-i-yes: installs 3.15 --default --upgrade" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
    check "interactive-i-yes: keeps 3.14 (no uninstall)" "! has_call 'python uninstall'"
    check "interactive-i-yes: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

    # 6. [i] + [n] -> installs 3.15 --upgrade (NO --default), runs uv python upgrade
    init_case "interactive-i-no"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty 'i\nn\n'
    check "interactive-i-no: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-i-no: installs 3.15 --upgrade without --default" "has_call 'python install 3.15 --upgrade' && ! has_call 'python install 3.15 --default'"
    check "interactive-i-no: runs uv python upgrade for existing minor" "has_call 'python upgrade'"
    check "interactive-i-no: keeps 3.14 (no uninstall)" "! has_call 'python uninstall'"
    check "interactive-i-no: OK|python|Python 3.14.11 (uv)" "has_row 'OK|python|Python 3.14.11 (uv)'"

    # 7. [s] skip -> stays on 3.14, runs uv python upgrade, logs skip
    init_case "interactive-skip"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty 's\n'
    check "interactive-skip: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-skip: does NOT install 3.15" "! has_call 'python install 3.15'"
    check "interactive-skip: runs uv python upgrade" "has_call 'python upgrade'"
    check "interactive-skip: logs skip message" "has_log 'Skipping Python 3.15'"
    check "interactive-skip: OK|python|Python 3.14.11 (uv)" "has_row 'OK|python|Python 3.14.11 (uv)'"

    # 8. [x] abort -> exits 2, runs no install/upgrade/uninstall
    init_case "interactive-abort"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty 'x\n'
    check "interactive-abort: exit 2" "[ \"\$(cat '$C/rc')\" = 2 ]"
    check "interactive-abort: no install/upgrade/uninstall" "! has_call 'python install 3.' && ! has_call 'python install --default' && ! has_call 'python upgrade' && ! has_call 'python uninstall'"

    # 9. Invalid input & empty Enter -> re-asks until valid
    init_case "interactive-reask"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty '\nbogus\nz\ns\n'
    check "interactive-reask: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-reask: prints please type one of u/i/s/x" "has_out 'please type one of u/i/s/x'"
    check "interactive-reask: eventually runs skip path (uv python upgrade)" "has_call 'python upgrade'"

    # 10. EOF at main menu -> safe default s
    init_case "interactive-eof-main"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty '\x04'
    check "interactive-eof-main: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-eof-main: defaults to s (no install 3.15)" "! has_call 'python install 3.15' && has_call 'python upgrade'"
    check "interactive-eof-main: EOF warning logged" "has_log 'No input at prompt (EOF)'"

    # 11. EOF at [y/n] default prompt -> safe default n
    init_case "interactive-eof-def"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    run_pty 'i\n\x04'
    check "interactive-eof-def: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "interactive-eof-def: defaults to n (installs 3.15 without --default)" "has_call 'python install 3.15 --upgrade' && ! has_call 'python install 3.15 --default'"
    check "interactive-eof-def: EOF warning logged" "has_log 'No input at prompt (EOF)'"

    # 11b. Multi-minor: 3.13 default + 3.14 install-dir alongside, 3.15 available -> [u] uninstalls 3.13 (NOT 3.14) and logs only 3.14 untouched
    init_case "multi-minor-default"
    write_json_multi_minor_default_313 "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.13.5"
    run_pty 'u\n'
    check "multi-minor-default: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "multi-minor-default: uninstalls default 3.13" "has_call 'python uninstall 3.13'"
    check "multi-minor-default: MUST NOT uninstall alongside 3.14" "! has_call 'python uninstall 3.14'"
    check "multi-minor-default: logs remaining minor 3.14 without uninstalled 3.13" "has_log 'Other installed Python minors (3.14) were left untouched'"
    check "multi-minor-default: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

    # 12. AITOOLS_FORCE=1 on PTY -> no prompt, installs 3.15 --default --upgrade, keeps 3.14
    init_case "force-flag"
    write_json_314_older "$C/list.json" "$C/home/.local/bin"
    write_py_shim "$C/home/.local/bin/python3" "3.14.11"
    CASE_FORCE="1"
    run_pty ""
    check "force-flag: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "force-flag: zero prompt" "! has_out 'choice [u/i/s/x]'"
    check "force-flag: installs 3.15 --default --upgrade" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
    check "force-flag: keeps 3.14 (no uninstall)" "! has_call 'python uninstall'"
    check "force-flag: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"
else
    printf 'SKIP interactive PTY cases (python3 not available)\n'
    SKIP=$((SKIP + 10))
fi

# --- 13. Non-interactive stdin -> no prompt, installs 3.15 --default, keeps 3.14
init_case "noninteractive-stdin"
write_json_314_older "$C/list.json" "$C/home/.local/bin"
write_py_shim "$C/home/.local/bin/python3" "3.14.11"
run_nonpty
check "noninteractive-stdin: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "noninteractive-stdin: installs 3.15 --default --upgrade" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
check "noninteractive-stdin: keeps 3.14 (no uninstall)" "! has_call 'python uninstall'"
check "noninteractive-stdin: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

# --- 14. --dry-run and AITOOLS_DRY_RUN=1 -> no prompt, no mutation -----------
init_case "dry-run-flag"
write_json_314_older "$C/list.json" "$C/home/.local/bin"
write_py_shim "$C/home/.local/bin/python3" "3.14.11"
run_nonpty --dry-run
check "dry-run --dry-run: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dry-run --dry-run: no install/upgrade/uninstall" "! has_call 'python install 3.' && ! has_call 'python upgrade' && ! has_call 'python uninstall'"
check "dry-run --dry-run: OK|python|dry-run:" "has_row_prefix 'OK|python|dry-run:'"

init_case "dry-run-env"
write_json_314_older "$C/list.json" "$C/home/.local/bin"
write_py_shim "$C/home/.local/bin/python3" "3.14.11"
CASE_DRY="1"
run_nonpty
check "dry-run AITOOLS_DRY_RUN=1: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dry-run AITOOLS_DRY_RUN=1: no mutation" "! has_call 'python install 3.' && ! has_call 'python upgrade' && ! has_call 'python uninstall'"
check "dry-run AITOOLS_DRY_RUN=1: OK|python|dry-run:" "has_row_prefix 'OK|python|dry-run:'"

# --- 15. Stderr isolation on uv python list JSON and python3 --version -------
init_case "stderr-isolation"
write_json_314_older "$C/list.json" "$C/home/.local/bin"
write_py_shim "$C/home/.local/bin/python3" "3.14.11" "Warning: noisy python3 stderr"
CASE_LIST_STDERR="warning: some experimental uv stderr line {not json"
CASE_PY_STDERR="Warning: noisy python3 stderr"
run_nonpty
check "stderr-isolation: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "stderr-isolation: JSON parsed cleanly and installed 3.15" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
check "stderr-isolation: OK|python|Python 3.15.3 (uv) clean" "has_row 'OK|python|Python 3.15.3 (uv)'"
check "stderr-isolation: no Warning leaked to summary" "! grep -F 'Warning:' '$C/summary' >/dev/null 2>&1"

# --- 16b. No-default latest minor (install-dir binary only, no bin shim) -> repairs default
init_case "no-default-repair"
write_json_315_no_default "$C/list.json" "$C/home/.local/bin"
run_nonpty
check "no-default-repair: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "no-default-repair: runs install 3.15 --default to repair missing shim" "has_call 'python install 3.15 --default --upgrade --preview-features python-install-default'"
check "no-default-repair: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

# --- 16. Old uv lacking --upgrade and --output-format -> graceful fallback ---
init_case "old-uv-fallback"
CASE_OLD="1"
run_nonpty
check "old-uv-fallback: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "old-uv-fallback: emits WARN and ACTION" "has_row_prefix 'WARN|python|' && has_row_prefix 'ACTION||Upgrade uv'"
check "old-uv-fallback: runs unpinned install without --upgrade" "has_call 'python install --default --preview-features python-install-default' && ! has_call '--upgrade'"
check "old-uv-fallback: OK|python|Python 3.15.3 (uv)" "has_row 'OK|python|Python 3.15.3 (uv)'"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
