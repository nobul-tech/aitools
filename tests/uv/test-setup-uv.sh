#!/usr/bin/env bash
# test-setup-uv.sh -- isolated-HOME regression tests for P0 fixes in
# scripts/setup-uv.sh (shadowed ~/.local/bin/uv install-first cleanup after
# verifying Homebrew uv, and Linux `uv self update` when Homebrew is absent).
#
# Cases (each runs in its own temp HOME, log dir, summary file, stubbed PATH):
#   brew-uptodate         uv under brew prefix -> runs `brew upgrade uv` -> OK
#   shadow-cleanup        uv at ~/.local/bin/uv + brew available -> installs
#                         brew uv, verifies brew uv --version, removes
#                         ~/.local/bin/uv so brew uv wins on PATH
#   shadow-verify-fail    uv at ~/.local/bin/uv + brew install fails -> MUST
#                         NOT remove ~/.local/bin/uv; keeps working uv + WARN
#   linux-self-update-ok  uv on PATH, no brew -> runs `uv self update` -> OK
#   linux-self-update-err uv on PATH, no brew, self update fails -> WARN + OK
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/uv/test-setup-uv.ps1). bash 3.2 compatible.
# Usage: bash tests/uv/test-setup-uv.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/uv/test-setup-uv.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/uv/test-setup-uv.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 19' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-uv.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
SUITE_START=$(date +%s)

case "$(uname -s)" in
    Darwin) PLATFORM="macos" ;;
    *)      PLATFORM="linux" ;;
esac

PASS=0
FAIL=0
SKIP=0
C=""

check() {
    if eval "$2"; then
        printf 'PASS %s\n' "$1"; PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1))
        if [ -n "$C" ]; then
            if [ -f "$C/rc" ]; then printf '      | rc=%s\n' "$(cat "$C/rc")"; fi
            if [ -f "$C/summary" ]; then
                printf '      | -- summary\n'
                perl -pe 's/\r//g; s/^/      | /' "$C/summary"
            fi
            if [ -f "$C/out" ]; then
                printf '      | -- out\n'
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 20
            fi
        fi
    fi
}

has_row() { grep -Fx -- "$1" "$C/summary" >/dev/null 2>&1; }
has_row_prefix() { grep -F -- "$1" "$C/summary" >/dev/null 2>&1; }

make_uv_bin() { # dest, ver, self_rc, new_ver_after_self
    local dest="$1" ver="$2" self_rc="${3:-0}" new_ver="${4:-$ver}"
    mkdir -p "$(dirname "$dest")"
    cat > "$dest" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_UV_LOG:-/dev/null}"
if [ "\${1:-}" = "--version" ]; then
    if [ -f "\${STUB_UV_VER_FILE:-/nonexistent}" ]; then
        cat "\$STUB_UV_VER_FILE"
    else
        printf 'uv %s\n' "$ver"
    fi
    exit 0
fi
if [ "\${1:-}" = "self" ] && [ "\${2:-}" = "update" ]; then
    if [ "$self_rc" -eq 0 ]; then
        if [ -n "\${STUB_UV_VER_FILE:-}" ]; then
            printf 'uv %s\n' "$new_ver" > "\$STUB_UV_VER_FILE"
        fi
        printf 'Successfully upgraded uv to %s\n' "$new_ver"
        exit 0
    else
        printf 'error: self-update unavailable\n' >&2
        exit "$self_rc"
    fi
fi
exit 0
EOF
    chmod +x "$dest"
}

make_brew_bin() { # brew_prefix, upgrade_rc, install_rc, brew_uv_ver
    local prefix="$1" upg_rc="$2" inst_rc="$3" uv_ver="$4"
    mkdir -p "$prefix/bin"
    cat > "$prefix/bin/brew" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BREW_LOG:-/dev/null}"
case "\${1:-}" in
    --prefix)
        printf '%s\n' "$prefix"
        exit 0 ;;
    upgrade)
        if [ "$upg_rc" -eq 0 ]; then
            printf 'Warning: uv %s already installed\n' "$uv_ver"
        else
            printf 'Error: brew upgrade failed\n' >&2
        fi
        exit "$upg_rc" ;;
    install)
        if [ "$inst_rc" -eq 0 ]; then
            cat > "$prefix/bin/uv" <<'UVEOF'
#!/usr/bin/env bash
printf 'uv $uv_ver\n'
exit 0
UVEOF
            chmod +x "$prefix/bin/uv"
            printf '==> Pouring uv--%s\n' "$uv_ver"
            exit 0
        else
            printf 'Error: brew install uv failed\n' >&2
            exit "$inst_rc"
        fi ;;
esac
exit 0
EOF
    chmod +x "$prefix/bin/brew"
}

run_uv_case() {
    local name="$1" run_path="$2"
    env -i \
        HOME="$C/home" \
        PATH="$run_path" \
        AITOOLS_LOG_DIR="$C/logs" \
        AITOOLS_SUMMARY_FILE="$C/summary" \
        STUB_UV_LOG="$C/uv.calls" \
        STUB_UV_VER_FILE="$C/uv.ver" \
        STUB_BREW_LOG="$C/brew.calls" \
        "$TB" "$SCRIPT" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

check "setup-uv.sh passes syntax check" "[ -f '$SCRIPT' ] && '$TB' -n '$SCRIPT'"

# --- 1. Brew-managed uv already up to date -----------------------------------
C="$TMP_ROOT/brew-uptodate"
mkdir -p "$C/home" "$C/logs" "$C/brew/bin"
: > "$C/summary"
make_brew_bin "$C/brew" 0 0 "0.13.15"
make_uv_bin "$C/brew/bin/uv" "0.13.15" 0 "0.13.15"
run_uv_case "brew-uptodate" "$C/brew/bin:/usr/bin:/bin"
check "brew-uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "brew-uptodate: runs brew upgrade uv" "grep -Fx 'upgrade uv' '$C/brew.calls' >/dev/null 2>&1"
check "brew-uptodate: OK|uv|uv 0.13.15" "has_row 'OK|uv|uv 0.13.15'"
check "brew-uptodate: no WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- 2. Shadowed ~/.local/bin/uv + brew available -> install-first cleanup ---
C="$TMP_ROOT/shadow-cleanup"
mkdir -p "$C/home/.local/bin" "$C/logs" "$C/brew/bin"
: > "$C/summary"
make_brew_bin "$C/brew" 0 0 "0.13.15"
make_uv_bin "$C/home/.local/bin/uv" "0.10.8" 0 "0.10.8"
run_uv_case "shadow-cleanup" "$C/home/.local/bin:$C/brew/bin:/usr/bin:/bin"
check "shadow-cleanup: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "shadow-cleanup: installs Homebrew uv" "grep -Fx 'install uv' '$C/brew.calls' >/dev/null 2>&1"
check "shadow-cleanup: removes shadowing ~/.local/bin/uv after brew verify" "[ ! -e '$C/home/.local/bin/uv' ]"
check "shadow-cleanup: Homebrew uv remains executable" "[ -x '$C/brew/bin/uv' ]"
check "shadow-cleanup: OK|uv|uv 0.13.15" "has_row 'OK|uv|uv 0.13.15'"

# --- 3. Shadowed ~/.local/bin/uv + brew install FAILS -> keep old uv! --------
C="$TMP_ROOT/shadow-verify-fail"
mkdir -p "$C/home/.local/bin" "$C/logs" "$C/brew/bin"
: > "$C/summary"
make_brew_bin "$C/brew" 1 1 "0.13.15"
make_uv_bin "$C/home/.local/bin/uv" "0.10.8" 0 "0.10.8"
run_uv_case "shadow-verify-fail" "$C/home/.local/bin:$C/brew/bin:/usr/bin:/bin"
check "shadow-verify-fail: exit 0 (existing uv still works)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "shadow-verify-fail: MUST NOT remove ~/.local/bin/uv" "[ -x '$C/home/.local/bin/uv' ]"
check "shadow-verify-fail: emits WARN + OK|uv|uv 0.10.8" "has_row_prefix 'WARN|uv|' && has_row 'OK|uv|uv 0.10.8'"

# --- 4. Linux / no brew: uv self update succeeds -----------------------------
C="$TMP_ROOT/linux-self-update-ok"
mkdir -p "$C/home/.local/bin" "$C/logs"
: > "$C/summary"
make_uv_bin "$C/home/.local/bin/uv" "0.10.8" 0 "0.13.15"
run_uv_case "linux-self-update-ok" "$C/home/.local/bin:/usr/bin:/bin"
check "linux-self-update-ok: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-self-update-ok: runs uv self update" "grep -Fx 'self update' '$C/uv.calls' >/dev/null 2>&1"
check "linux-self-update-ok: OK|uv|uv 0.13.15" "has_row 'OK|uv|uv 0.13.15'"
check "linux-self-update-ok: no WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- 5. Linux / no brew: uv self update fails -> WARN + still OK -------------
C="$TMP_ROOT/linux-self-update-err"
mkdir -p "$C/home/.local/bin" "$C/logs"
: > "$C/summary"
make_uv_bin "$C/home/.local/bin/uv" "0.10.8" 1 "0.10.8"
run_uv_case "linux-self-update-err" "$C/home/.local/bin:/usr/bin:/bin"
check "linux-self-update-err: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-self-update-err: runs uv self update" "grep -Fx 'self update' '$C/uv.calls' >/dev/null 2>&1"
check "linux-self-update-err: emits WARN uv self update failed" "has_row_prefix 'WARN|uv|uv self update failed'"
check "linux-self-update-err: still emits OK|uv|uv 0.10.8" "has_row 'OK|uv|uv 0.10.8'"

# --- 6. Broken brew --prefix (empty) -> warns and keeps existing uv ----------
C="$TMP_ROOT/empty-brew-prefix"
mkdir -p "$C/home/.local/bin" "$C/logs" "$C/brew/bin"
: > "$C/summary"
cat > "$C/brew/bin/brew" <<'BEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_BREW_LOG:-/dev/null}"
if [ "${1:-}" = "--prefix" ]; then exit 1; fi
exit 0
BEOF
chmod +x "$C/brew/bin/brew"
make_uv_bin "$C/home/.local/bin/uv" "0.10.8" 0 "0.10.8"
run_uv_case "empty-brew-prefix" "$C/home/.local/bin:$C/brew/bin:/usr/bin:/bin"
check "empty-brew-prefix: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "empty-brew-prefix: does NOT run brew install uv" "! grep -Fx 'install uv' '$C/brew.calls' >/dev/null 2>&1"
check "empty-brew-prefix: keeps ~/.local/bin/uv" "[ -x '$C/home/.local/bin/uv' ]"
check "empty-brew-prefix: emits WARN about empty brew --prefix" "has_row_prefix 'WARN|uv|brew is on PATH'"
check "empty-brew-prefix: still emits OK|uv|uv 0.10.8" "has_row 'OK|uv|uv 0.10.8'"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
