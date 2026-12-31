#!/usr/bin/env bash
# test-setup-codex.sh -- isolated-HOME tests for scripts/setup-codex.sh
#
# Intent:
#   Purpose: Verify scripts/setup-codex.sh install, rerun upgrade, minVersion
#     enforcement, install-first non-preferred channel migration, stderr-aware
#     auth check, dry-run, help, and error handling under an isolated HOME.
#   Scope: Isolated POSIX unit tests for scripts/setup-codex.sh (zero network
#     access, zero real-HOME mutations). Windows tests live in
#     tests/codex/test-setup-codex.ps1.
#   Audience: Contributors, CI (macOS and Linux), and reviewers verifying
#     OpenAI Codex CLI adoption.
#
# Cases (each runs under its own temp HOME, CODEX_HOME, log dir, summary file,
# and sanitized stubbed PATH -- never touches real HOME or the network):
#   fresh-install                   absent -> install.sh (CODEX_NON_INTERACTIVE=1) -> OK|0.180.0
#   fresh-install-curl              AITOOLS_CODEX_INSTALL_SCRIPT unset -> stubbed curl download -> OK|0.180.0
#   fresh-install-curl-fail         stubbed curl fails -> exit 1, ERROR, no OK
#   curl-install-sigterm-cleanup    SIGTERM during downloaded installer -> EXIT/TERM trap cleans temp files
#   fresh-install-not-on-path       ~/.local/bin absent from PATH -> exit 1, ERROR + ACTION
#   upgrade-outdated                standalone 0.177.4 -> codex update (CODEX_NON_INTERACTIVE=1) -> OK|0.180.0
#   uptodate                        standalone 0.180.0 -> codex update idempotent -> OK|0.180.0, 0 WARN/ERROR
#   upgrade-fail-allowed-ver        standalone 0.179.0 (>= 0.39.0), update fails -> exit 0, WARN + OK|0.179.0
#   upgrade-fail-blocked-ver        standalone 0.38.0 (< 0.39.0), update fails -> exit 1, ERROR + ACTION, no OK
#   upgrade-from-blocked-ver        standalone 0.38.0 -> codex update succeeds to 0.180.0 -> exit 0, OK|0.180.0
#   blocked-version-install         installer yields 0.38.0 (<= 0.38.0) -> exit 1, ERROR + ACTION, no OK
#   blocked-version-prerelease      installer yields 0.39.0-alpha.1 (< 0.39.0) -> exit 1, ERROR, no OK
#   min-version-boundary            installer yields 0.39.0 (exact minVersion) -> exit 0, OK|0.39.0
#   migrate-brew                    brew cask codex -> install-first verify then brew uninstall --cask codex; preserves ChatGPT.app, Codex.app, app-server-daemon
#   migrate-npm                     npm @openai/codex -> install-first verify then npm uninstall -g @openai/codex
#   migrate-bun                     bun @openai/codex -> install-first verify then bun remove -g @openai/codex
#   migrate-install-fail-keeps-old  npm present, standalone install fails -> npm uninstall NOT called, npm kept
#   migrate-blocked-keeps-old       npm present, standalone yields 0.38.0 -> npm uninstall NOT called, npm kept
#   unknown-source-shadow           unknown binary earlier on PATH -> NOT deleted, exit 1, shadowed ERROR + ACTION
#   auth-logged-in-stderr           codex login status exit 0 + stderr text (empty stdout) -> OK, 0 WARN, logged
#   auth-not-logged-in-stderr       codex login status exit 1 + DISPLAY=:0 -> exit 0, OK + WARN + ACTION codex login
#   auth-not-logged-in-headless     codex login status exit 1 without GUI capability -> recommends --device-auth
#   auth-not-logged-in-cloud        Linux claude-code-web auth exit 1 -> recommends codex login --device-auth
#   dryrun-fresh                    --dry-run absent -> exit 0, dry-run: would install, zero mutations
#   dryrun-existing-env             AITOOLS_DRY_RUN=1 standalone -> exit 0, dry-run: would upgrade, zero mutations
#   dryrun-migrate                  --dry-run npm present -> exit 0, dry-run: would migrate, zero mutations
#   cli-help-long                   --help -> exit 0, prints Usage:, zero mutations, no summary rows
#   cli-help-short                  -h -> exit 0, prints Usage:, zero mutations
#   cli-unknown-flag                --bogus -> exit 2, mentions Unknown option, zero mutations
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/codex/test-setup-codex.ps1). bash 3.2 compatible.
# Usage: bash tests/codex/test-setup-codex.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/codex/test-setup-codex.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/codex/test-setup-codex.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 47' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-codex.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
SUITE_START=$(date +%s)

case "$(uname -s)" in
    Darwin) PLATFORM="macos" ;;
    *)      PLATFORM="linux" ;;
esac

# Build a sanitized POSIX system-tools dir so host binaries (codex, brew, npm,
# bun, curl) never leak into isolated test cases.
SYSBIN="$TMP_ROOT/sysbin"
mkdir -p "$SYSBIN"
for util in bash sh env uname date dirname basename mkdir rm cat tr grep sed perl readlink stat chmod mktemp cp mv ln wc cut tee tail sort find hostname od ls; do
    util_path=$(command -v "$util" 2>/dev/null || true)
    if [ -n "$util_path" ] && [ -x "$util_path" ]; then
        ln -sf "$util_path" "$SYSBIN/$util"
    fi
done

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
            for f in rc summary order.log install.calls codex.calls curl.calls brew.calls npm.calls bun.calls out; do
                if [ -f "$C/$f" ]; then
                    printf '      | -- %s\n' "$f"
                    perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/$f" | tail -n 20
                fi
            done
        fi
    fi
}

has_row() { # exact summary line
    grep -Fx -- "$1" "$C/summary" >/dev/null 2>&1
}

has_row_prefix() { # prefix match in summary
    grep -F -- "$1" "$C/summary" >/dev/null 2>&1
}

# make_codex_bin <dest_path> <version> [update_mode] [update_target_ver] [auth_rc]
# Realistic Codex CLI stub:
#   --version: prints "codex-cli <version>" (from mutable version file if present)
#   update: requires CODEX_NON_INTERACTIVE=1 (exits 99 if missing!); updates version
#           file when update_mode=upgrade, stays idempotent on uptodate, fails on fail
#   login status: writes human text strictly to STDERR (empty stdout!), exits auth_rc
make_codex_bin() {
    local dest="$1" ver="$2" upg_mode="${3:-uptodate}" upg_target="${4:-$ver}" auth_rc="${5:-0}"
    local ver_file="${dest}.ver"
    mkdir -p "$(dirname "$dest")"
    printf '%s\n' "$ver" > "$ver_file"
    cat > "$dest" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_CODEX_LOG:-/dev/null}"
printf 'codex %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
VER_FILE="$ver_file"
UPG_MODE="$upg_mode"
UPG_TARGET="$upg_target"
AUTH_RC="$auth_rc"
CUR_VER=\$(cat "\$VER_FILE" 2>/dev/null || printf '%s' "$ver")
case "\${1:-}" in
    --version|-V)
        printf 'codex-cli %s\n' "\$CUR_VER"
        exit 0 ;;
    update)
        if [ "\${CODEX_NON_INTERACTIVE:-}" != "1" ]; then
            printf 'FATAL: CODEX_NON_INTERACTIVE=1 required for codex update\n' >&2
            exit 99
        fi
        case "\$UPG_MODE" in
            fail)
                printf 'error: network timeout while fetching release metadata\n' >&2
                exit 1 ;;
            upgrade)
                printf '%s\n' "\$UPG_TARGET" > "\$VER_FILE"
                printf '==> Updating Codex CLI from %s to %s\n' "\$CUR_VER" "\$UPG_TARGET"
                printf 'Update ran successfully!\n'
                exit 0 ;;
            uptodate|*)
                printf 'Update ran successfully!\n'
                exit 0 ;;
        esac ;;
    login)
        if [ "\${2:-}" = "status" ]; then
            if [ "\$AUTH_RC" -eq 0 ]; then
                printf 'Logged in using ChatGPT\n' >&2
                exit 0
            else
                printf 'Not logged in\n' >&2
                exit 1
            fi
        fi
        exit 0 ;;
esac
exit 0
EOF
    chmod +x "$dest"
}

# make_standalone_installed <case_dir> <version> [update_mode] [update_target_ver] [auth_rc]
# Seeds realistic standalone layout:
#   $CODEX_HOME/packages/standalone/releases/<ver>/bin/codex
#   $CODEX_HOME/packages/standalone/current -> releases/<ver>
#   $HOME/.local/bin/codex -> $CODEX_HOME/packages/standalone/current/bin/codex
make_standalone_installed() {
    local cdir="$1" ver="$2" upg_mode="${3:-uptodate}" upg_target="${4:-$ver}" auth_rc="${5:-0}"
    local codex_home="$cdir/home/.codex"
    local rel_dir="$codex_home/packages/standalone/releases/$ver"
    mkdir -p "$rel_dir/bin" "$cdir/home/.local/bin"
    make_codex_bin "$rel_dir/bin/codex" "$ver" "$upg_mode" "$upg_target" "$auth_rc"
    ln -sfn "$rel_dir" "$codex_home/packages/standalone/current"
    ln -sfn "$codex_home/packages/standalone/current/bin/codex" "$cdir/home/.local/bin/codex"
}

# make_installer_script <dest_path> <target_ver> [install_rc] [auth_rc]
# Simulates https://chatgpt.com/codex/install.sh. Enforces CODEX_NON_INTERACTIVE=1.
make_installer_script() {
    local dest="$1" target_ver="$2" inst_rc="${3:-0}" auth_rc="${4:-0}"
    mkdir -p "$(dirname "$dest")"
    cat > "$dest" <<EOF
#!/usr/bin/env sh
printf 'install.sh CODEX_NON_INTERACTIVE=%s\n' "\${CODEX_NON_INTERACTIVE:-unset}" >> "\${STUB_INSTALL_LOG:-/dev/null}"
printf 'install.sh\n' >> "\${STUB_ORDER_LOG:-/dev/null}"
if [ "\${CODEX_NON_INTERACTIVE:-}" != "1" ]; then
    printf 'FATAL: CODEX_NON_INTERACTIVE=1 must be set when running install.sh\n' >&2
    exit 99
fi
if [ "$inst_rc" -ne 0 ]; then
    printf 'error: simulated standalone installer failure\n' >&2
    exit "$inst_rc"
fi
CODEX_DIR="\${CODEX_HOME:-\$HOME/.codex}"
REL_DIR="\$CODEX_DIR/packages/standalone/releases/$target_ver"
mkdir -p "\$REL_DIR/bin" "\$HOME/.local/bin"
cat > "\$REL_DIR/bin/codex" <<'BIN'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_CODEX_LOG:-/dev/null}"
printf 'codex %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
case "\${1:-}" in
    --version|-V)
        printf 'codex-cli __VER__\n'
        exit 0 ;;
    update)
        if [ "\${CODEX_NON_INTERACTIVE:-}" != "1" ]; then
            printf 'FATAL: CODEX_NON_INTERACTIVE=1 required\n' >&2
            exit 99
        fi
        printf 'Update ran successfully!\n'
        exit 0 ;;
    login)
        if [ "\${2:-}" = "status" ]; then
            if [ "__AUTH_RC__" -eq 0 ]; then
                printf 'Logged in using ChatGPT\n' >&2
                exit 0
            else
                printf 'Not logged in\n' >&2
                exit 1
            fi
        fi
        exit 0 ;;
esac
exit 0
BIN
perl -pi -e "s/__VER__/$target_ver/g; s/__AUTH_RC__/$auth_rc/g" "\$REL_DIR/bin/codex"
chmod +x "\$REL_DIR/bin/codex"
ln -sfn "\$REL_DIR" "\$CODEX_DIR/packages/standalone/current"
ln -sfn "\$CODEX_DIR/packages/standalone/current/bin/codex" "\$HOME/.local/bin/codex"
printf 'Codex CLI %s installed successfully.\n' "$target_ver"
exit 0
EOF
    chmod +x "$dest"
}

# make_curl_stub <bin_dir> <payload_script> [curl_rc]
make_curl_stub() {
    local bindir="$1" payload="$2" curl_rc="${3:-0}"
    mkdir -p "$bindir"
    cat > "$bindir/curl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_CURL_LOG:-/dev/null}"
printf 'curl %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
if [ "$curl_rc" -ne 0 ]; then
    printf 'curl: (22) The requested URL returned error: 503\n' >&2
    exit "$curl_rc"
fi
out_file=""
prev=""
for a in "\$@"; do
    if [ "\$prev" = "-o" ]; then out_file="\$a"; fi
    prev="\$a"
done
if [ -n "\$out_file" ]; then
    cp "$payload" "\$out_file"
else
    cat "$payload"
fi
exit 0
EOF
    chmod +x "$bindir/curl"
}

# make_brew_codex <brew_prefix> <ver> [uninstall_rc]
make_brew_codex() {
    local prefix="$1" ver="$2" uninst_rc="${3:-0}"
    mkdir -p "$prefix/bin" "$prefix/Caskroom/codex/$ver/bin" "$prefix/var/casks"
    make_codex_bin "$prefix/Caskroom/codex/$ver/bin/codex" "$ver" "uptodate" "$ver" 0
    ln -sfn "../Caskroom/codex/$ver/bin/codex" "$prefix/bin/codex"
    printf '%s\n' "$ver" > "$prefix/var/casks/codex"
    printf '26.1218\n' > "$prefix/var/casks/chatgpt"
    printf '26.513\n' > "$prefix/var/casks/codex-app"
    cat > "$prefix/bin/brew" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BREW_LOG:-/dev/null}"
printf 'brew %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
PREFIX="$prefix"
UNINST_RC="$uninst_rc"
case "\${1:-}" in
    --prefix)
        printf '%s\n' "\$PREFIX"
        exit 0 ;;
    list)
        if [ "\${2:-}" = "--cask" ] && [ -n "\${3:-}" ]; then
            if [ -f "\$PREFIX/var/casks/\${3}" ]; then
                printf '%s\n' "\${3}"
                exit 0
            fi
            printf 'Error: Cask %s is not installed.\n' "\${3}" >&2
            exit 1
        fi
        exit 1 ;;
    uninstall)
        if [ "\${2:-}" = "--cask" ] && [ "\${3:-}" = "codex" ]; then
            if [ "\$UNINST_RC" -ne 0 ]; then
                printf 'Error: brew uninstall --cask codex failed (simulated)\n' >&2
                exit "\$UNINST_RC"
            fi
            rm -f "\$PREFIX/bin/codex" "\$PREFIX/var/casks/codex"
            rm -rf "\$PREFIX/Caskroom/codex"
            printf '==> Uninstalling Cask codex\n'
            exit 0
        fi
        printf 'FATAL: must NEVER uninstall cask %s\n' "\${3:-}" >&2
        exit 98 ;;
esac
exit 0
EOF
    chmod +x "$prefix/bin/brew"
}

# make_npm_codex <npm_prefix> <ver> [uninstall_rc]
make_npm_codex() {
    local prefix="$1" ver="$2" uninst_rc="${3:-0}"
    mkdir -p "$prefix/bin" "$prefix/lib/node_modules/@openai/codex/bin"
    make_codex_bin "$prefix/lib/node_modules/@openai/codex/bin/codex.js" "$ver" "uptodate" "$ver" 0
    ln -sfn "../lib/node_modules/@openai/codex/bin/codex.js" "$prefix/bin/codex"
    cat > "$prefix/bin/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_NPM_LOG:-/dev/null}"
printf 'npm %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
PREFIX="$prefix"
VER="$ver"
UNINST_RC="$uninst_rc"
case "\${1:-}" in
    prefix)
        printf '%s\n' "\$PREFIX"
        exit 0 ;;
    ls|list)
        if [ -d "\$PREFIX/lib/node_modules/@openai/codex" ]; then
            printf '%s\n└── @openai/codex@%s\n' "\$PREFIX" "\$VER"
            exit 0
        fi
        exit 1 ;;
    uninstall)
        if [ "\$UNINST_RC" -ne 0 ]; then
            printf 'npm error uninstall failed (simulated)\n' >&2
            exit "\$UNINST_RC"
        fi
        rm -f "\$PREFIX/bin/codex"
        rm -rf "\$PREFIX/lib/node_modules/@openai/codex"
        printf 'removed 1 package in 80ms\n'
        exit 0 ;;
esac
exit 0
EOF
    chmod +x "$prefix/bin/npm"
}

# make_bun_codex <bun_home> <ver> [uninstall_rc]
make_bun_codex() {
    local bhome="$1" ver="$2" uninst_rc="${3:-0}"
    mkdir -p "$bhome/bin" "$bhome/install/global/node_modules/@openai/codex/bin"
    make_codex_bin "$bhome/install/global/node_modules/@openai/codex/bin/codex.js" "$ver" "uptodate" "$ver" 0
    ln -sfn "../install/global/node_modules/@openai/codex/bin/codex.js" "$bhome/bin/codex"
    cat > "$bhome/bin/bun" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BUN_LOG:-/dev/null}"
printf 'bun %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
BHOME="$bhome"
VER="$ver"
UNINST_RC="$uninst_rc"
case "\${1:-}" in
    pm)
        if [ "\${2:-}" = "ls" ]; then
            if [ -d "\$BHOME/install/global/node_modules/@openai/codex" ]; then
                printf '%s/install/global node_modules\n└── @openai/codex@%s\n' "\$BHOME" "\$VER"
                exit 0
            fi
            printf '%s/install/global node_modules\n' "\$BHOME"
            exit 0
        fi
        exit 0 ;;
    remove)
        if [ "\$UNINST_RC" -ne 0 ]; then
            printf 'error: bun remove failed (simulated)\n' >&2
            exit "\$UNINST_RC"
        fi
        rm -f "\$BHOME/bin/codex"
        rm -rf "\$BHOME/install/global/node_modules/@openai/codex"
        printf 'removed @openai/codex\n'
        exit 0 ;;
esac
exit 0
EOF
    chmod +x "$bhome/bin/bun"
}

EXTRA_DRY_ENV=""
EXTRA_INSTALL_SCRIPT=""
EXTRA_AITOOLS_ENV=""
EXTRA_BUN_INSTALL=""
EXTRA_DISPLAY=""
INCLUDE_LOCAL_BIN="true"

# run_case <name> <extra_path_prefix> [script_args...]
run_case() {
    local name="$1" extra_path="$2"
    shift 2
    C="$TMP_ROOT/$name"
    mkdir -p "$C/home/.local/bin" "$C/home/.codex" "$C/logs" "$C/tmp"
    : > "$C/summary"
    local run_path="$SYSBIN"
    if [ "$INCLUDE_LOCAL_BIN" = "true" ]; then
        run_path="$C/home/.local/bin:${run_path}"
    fi
    if [ -n "$extra_path" ]; then
        run_path="${extra_path}:${run_path}"
    fi
    local env_args=()
    env_args+=(HOME="$C/home")
    env_args+=(CODEX_HOME="$C/home/.codex")
    env_args+=(TMPDIR="$C/tmp")
    env_args+=(PATH="$run_path")
    env_args+=(AITOOLS_LOG_DIR="$C/logs")
    env_args+=(AITOOLS_SUMMARY_FILE="$C/summary")
    env_args+=(STUB_INSTALL_LOG="$C/install.calls")
    env_args+=(STUB_CODEX_LOG="$C/codex.calls")
    env_args+=(STUB_CURL_LOG="$C/curl.calls")
    env_args+=(STUB_BREW_LOG="$C/brew.calls")
    env_args+=(STUB_NPM_LOG="$C/npm.calls")
    env_args+=(STUB_BUN_LOG="$C/bun.calls")
    env_args+=(STUB_ORDER_LOG="$C/order.log")
    if [ -n "$EXTRA_INSTALL_SCRIPT" ]; then
        env_args+=(AITOOLS_CODEX_INSTALL_SCRIPT="$EXTRA_INSTALL_SCRIPT")
    fi
    if [ -n "$EXTRA_DRY_ENV" ]; then
        env_args+=(AITOOLS_DRY_RUN="$EXTRA_DRY_ENV")
    fi
    if [ -n "$EXTRA_AITOOLS_ENV" ]; then
        env_args+=(AITOOLS_ENVIRONMENT="$EXTRA_AITOOLS_ENV")
    fi
    if [ -n "$EXTRA_BUN_INSTALL" ]; then
        env_args+=(BUN_INSTALL="$EXTRA_BUN_INSTALL")
    fi
    if [ -n "$EXTRA_DISPLAY" ]; then
        env_args+=(DISPLAY="$EXTRA_DISPLAY")
    fi
    env -i "${env_args[@]}" "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

# --- 0. Script presence, exec bit, syntax, version_meets_min -----------------
check "setup-codex.sh exists, is executable, passes syntax check" \
    "[ -f '$SCRIPT' ] && [ -x '$SCRIPT' ] && '$TB' -n '$SCRIPT'"

perl -ne '$in=1 if /^version_meets_min\(\)/; print if $in; $in=0 if $in && /^\}$/' "$SCRIPT" > "$TMP_ROOT/test-vmm.sh"
cat >> "$TMP_ROOT/test-vmm.sh" <<'EOF'
! version_meets_min "1.0" "0.39.0" || exit 11
! version_meets_min "99.0" "0.39.0" || exit 12
! version_meets_min "1.0.0.1" "0.39.0" || exit 13
! version_meets_min "1..0" "0.39.0" || exit 14
! version_meets_min "" "0.39.0" || exit 15
! version_meets_min "0.38.0" "0.39.0" || exit 16
! version_meets_min "0.39.0-alpha.1" "0.39.0" || exit 17
version_meets_min "0.39.0" "0.39.0" || exit 18
version_meets_min "0.180.0" "0.39.0" || exit 19
version_meets_min "1.0.0-rc.1" "0.39.0" || exit 20
EOF
check "version_meets_min: rejects 2-part, 4-part, empty-segment, and < minVersion; accepts >= minVersion" \
    "\"$TB\" '$TMP_ROOT/test-vmm.sh'"

# --- 1. Fresh install via AITOOLS_CODEX_INSTALL_SCRIPT -----------------------
C="$TMP_ROOT/fresh-install"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case fresh-install ""
EXTRA_INSTALL_SCRIPT=""
check "fresh-install: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "fresh-install: install.sh ran with CODEX_NON_INTERACTIVE=1" \
    "grep -Fx 'install.sh CODEX_NON_INTERACTIVE=1' '$C/install.calls' >/dev/null 2>&1"
check "fresh-install: OK|codex|0.180.0 emitted" "has_row 'OK|codex|0.180.0'"
check "fresh-install: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- 2. Fresh install via stubbed curl download ------------------------------
C="$TMP_ROOT/fresh-install-curl"
make_installer_script "$C/payload-install.sh" "0.180.0" 0 0
make_curl_stub "$C/tools/bin" "$C/payload-install.sh" 0
run_case fresh-install-curl "$C/tools/bin"
check "fresh-install-curl: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "fresh-install-curl: curl fetched https://chatgpt.com/codex/install.sh" \
    "grep -F 'https://chatgpt.com/codex/install.sh' '$C/curl.calls' >/dev/null 2>&1"
check "fresh-install-curl: downloaded script ran with CODEX_NON_INTERACTIVE=1" \
    "grep -Fx 'install.sh CODEX_NON_INTERACTIVE=1' '$C/install.calls' >/dev/null 2>&1"
check "fresh-install-curl: OK|codex|0.180.0 emitted" "has_row 'OK|codex|0.180.0'"

# --- 3. Fresh install curl download failure ----------------------------------
C="$TMP_ROOT/fresh-install-curl-fail"
make_installer_script "$C/payload-install.sh" "0.180.0" 0 0
make_curl_stub "$C/tools/bin" "$C/payload-install.sh" 22
run_case fresh-install-curl-fail "$C/tools/bin"
check "fresh-install-curl-fail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "fresh-install-curl-fail: ERROR download failed recorded" \
    "has_row_prefix 'ERROR|codex|Codex CLI download failed'"
check "fresh-install-curl-fail: no OK row emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 3b. SIGTERM during downloaded installer cleans up temp files ------------
C="$TMP_ROOT/curl-install-sigterm-cleanup"
mkdir -p "$C/home/.local/bin" "$C/home/.codex" "$C/logs" "$C/tmp" "$C/tools/bin"
: > "$C/summary"
cat > "$C/payload-sigterm.sh" <<'EOF'
#!/usr/bin/env sh
printf '%s\n' "$0" > "$STUB_DL_PATH_FILE"
printf 'sigterm-payload-ran\n' >> "${STUB_INSTALL_LOG:-/dev/null}"
target_pid=$(cat "$STUB_SETUP_PID_FILE")
kill -TERM "$target_pid"
exit 0
EOF
chmod +x "$C/payload-sigterm.sh"
make_curl_stub "$C/tools/bin" "$C/payload-sigterm.sh" 0
env -i \
    HOME="$C/home" \
    CODEX_HOME="$C/home/.codex" \
    TMPDIR="$C/tmp" \
    PATH="$C/tools/bin:$C/home/.local/bin:$SYSBIN" \
    AITOOLS_LOG_DIR="$C/logs" \
    AITOOLS_SUMMARY_FILE="$C/summary" \
    STUB_CURL_LOG="$C/curl.calls" \
    STUB_INSTALL_LOG="$C/install.calls" \
    STUB_ORDER_LOG="$C/order.log" \
    STUB_SETUP_PID_FILE="$C/setup.pid" \
    STUB_DL_PATH_FILE="$C/dl.path" \
    "$TB" -c 'printf "%s\n" "$$" > "$1"; exec "$2" "$3"' _ "$C/setup.pid" "$TB" "$SCRIPT" \
    < /dev/null > "$C/out" 2>&1
echo $? > "$C/rc"
DL_PATH=""
if [ -f "$C/dl.path" ]; then DL_PATH=$(cat "$C/dl.path"); fi
check "curl-install-sigterm-cleanup: downloaded payload ran and setup exited non-zero" \
    "[ \"\$(cat '$C/rc')\" != 0 ] && grep -Fx 'sigterm-payload-ran' '$C/install.calls' >/dev/null 2>&1 && [ -n '$DL_PATH' ]"
check "curl-install-sigterm-cleanup: temp installer removed on SIGTERM" \
    "[ -n '$DL_PATH' ] && [ ! -e '$DL_PATH' ] && [ -z \"\$(ls -A '$C/tmp')\" ]"
if [ -n "$DL_PATH" ] && [ -e "$DL_PATH" ]; then rm -f "$DL_PATH"; fi

# --- 4. Fresh install not on PATH -> ERROR + ACTION --------------------------
C="$TMP_ROOT/fresh-install-not-on-path"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
INCLUDE_LOCAL_BIN="false"
run_case fresh-install-not-on-path ""
INCLUDE_LOCAL_BIN="true"
EXTRA_INSTALL_SCRIPT=""
check "fresh-install-not-on-path: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "fresh-install-not-on-path: ERROR installed but not on PATH" \
    "has_row_prefix 'ERROR|codex|installed but not on PATH|'"
check "fresh-install-not-on-path: ACTION emitted" "has_row_prefix 'ACTION||'"
check "fresh-install-not-on-path: no OK row emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 5. Already installed outdated (0.177.4 -> 0.180.0 via codex update) -----
C="$TMP_ROOT/upgrade-outdated"
make_standalone_installed "$C" "0.177.4" "upgrade" "0.180.0" 0
run_case upgrade-outdated ""
check "upgrade-outdated: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "upgrade-outdated: codex update invoked (no silent skip)" \
    "grep -Fx 'update' '$C/codex.calls' >/dev/null 2>&1"
check "upgrade-outdated: OK|codex|0.180.0 emitted" "has_row 'OK|codex|0.180.0'"
check "upgrade-outdated: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- 6. Already installed up-to-date (0.180.0 -> 0.180.0 idempotent) ---------
C="$TMP_ROOT/uptodate"
make_standalone_installed "$C" "0.180.0" "uptodate" "0.180.0" 0
run_case uptodate ""
check "uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "uptodate: codex update invoked" "grep -Fx 'update' '$C/codex.calls' >/dev/null 2>&1"
check "uptodate: OK|codex|0.180.0 emitted" "has_row 'OK|codex|0.180.0'"
check "uptodate: zero warnings and zero errors" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- 7. codex update fails on allowed version (>= 0.39.0) -> Standard 3 WARN+OK
C="$TMP_ROOT/upgrade-fail-allowed-ver"
make_standalone_installed "$C" "0.179.0" "fail" "0.180.0" 0
run_case upgrade-fail-allowed-ver ""
check "upgrade-fail-allowed-ver: exit 0 (Standard 3 fallback)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "upgrade-fail-allowed-ver: WARN codex update failed" \
    "has_row_prefix 'WARN|codex|codex update failed'"
check "upgrade-fail-allowed-ver: OK|codex|0.179.0 emitted" "has_row 'OK|codex|0.179.0'"
check "upgrade-fail-allowed-ver: no ERROR rows" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- 8. codex update fails on blocked version (< 0.39.0) -> ERROR, no OK -----
C="$TMP_ROOT/upgrade-fail-blocked-ver"
make_standalone_installed "$C" "0.38.0" "fail" "0.180.0" 0
run_case upgrade-fail-blocked-ver ""
check "upgrade-fail-blocked-ver: exit 1 (blocked version must NOT emit OK)" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "upgrade-fail-blocked-ver: ERROR blocked version recorded" \
    "has_row_prefix 'ERROR|codex|codex update failed on blocked version'"
check "upgrade-fail-blocked-ver: ACTION emitted" "has_row_prefix 'ACTION||'"
check "upgrade-fail-blocked-ver: no OK row emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 9. Already installed blocked version 0.38.0 -> codex update fixes it ----
C="$TMP_ROOT/upgrade-from-blocked-ver"
make_standalone_installed "$C" "0.38.0" "upgrade" "0.180.0" 0
run_case upgrade-from-blocked-ver ""
check "upgrade-from-blocked-ver: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "upgrade-from-blocked-ver: OK|codex|0.180.0 emitted" "has_row 'OK|codex|0.180.0'"
check "upgrade-from-blocked-ver: no ERROR rows" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- 10. Blocked version installed (0.38.0 <= 0.38.0) -> ERROR + ACTION ------
C="$TMP_ROOT/blocked-version-install"
make_installer_script "$C/fake-install.sh" "0.38.0" 0 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case blocked-version-install ""
EXTRA_INSTALL_SCRIPT=""
check "blocked-version-install: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "blocked-version-install: ERROR blocked version (0.38.0 < 0.39.0)" \
    "has_row_prefix 'ERROR|codex|blocked version (0.38.0 < 0.39.0)|'"
check "blocked-version-install: ACTION emitted" "has_row_prefix 'ACTION||'"
check "blocked-version-install: no OK row emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 11. Blocked prerelease (0.39.0-alpha.1 < 0.39.0) -> ERROR ---------------
C="$TMP_ROOT/blocked-version-prerelease"
make_installer_script "$C/fake-install.sh" "0.39.0-alpha.1" 0 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case blocked-version-prerelease ""
EXTRA_INSTALL_SCRIPT=""
check "blocked-version-prerelease: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "blocked-version-prerelease: ERROR blocked version" \
    "has_row_prefix 'ERROR|codex|blocked version (0.39.0-alpha.1 < 0.39.0)|'"
check "blocked-version-prerelease: no OK row emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 12. Exact minVersion boundary (0.39.0) -> PASS --------------------------
C="$TMP_ROOT/min-version-boundary"
make_installer_script "$C/fake-install.sh" "0.39.0" 0 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case min-version-boundary ""
EXTRA_INSTALL_SCRIPT=""
check "min-version-boundary: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "min-version-boundary: OK|codex|0.39.0 emitted" "has_row 'OK|codex|0.39.0'"
check "min-version-boundary: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- 13. Non-preferred Homebrew cask codex -> install-first + preserve desktop
C="$TMP_ROOT/migrate-brew"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
make_brew_codex "$C/brew-prefix" "0.176.0" 0
mkdir -p "$C/home/.codex/packages/app-server-daemon/current/bin" "$C/Applications/ChatGPT.app" "$C/Applications/Codex.app"
printf 'keep-daemon\n' > "$C/home/.codex/packages/app-server-daemon/current/bin/codex"
printf 'keep-chatgpt\n' > "$C/Applications/ChatGPT.app/marker"
printf 'keep-codex-app\n' > "$C/Applications/Codex.app/marker"
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case migrate-brew "$C/brew-prefix/bin"
EXTRA_INSTALL_SCRIPT=""
check "migrate-brew: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "migrate-brew: install.sh ran BEFORE brew uninstall --cask codex (install-first)" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$i, \$u) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$i = \$k if \$i < 0 && \$l[\$k] =~ /^install\.sh\$/;
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^brew uninstall --cask codex\$/;
    }
    exit((\$i >= 0 && \$u > \$i) ? 0 : 1);
' '$C/order.log'"
check "migrate-brew: old brew codex removed" "[ ! -e '$C/brew-prefix/bin/codex' ]"
check "migrate-brew: ChatGPT.app, Codex.app, and app-server-daemon preserved" \
    "[ -f '$C/Applications/ChatGPT.app/marker' ] && [ -f '$C/Applications/Codex.app/marker' ] && [ -f '$C/home/.codex/packages/app-server-daemon/current/bin/codex' ] && [ -f '$C/brew-prefix/var/casks/chatgpt' ] && [ -f '$C/brew-prefix/var/casks/codex-app' ]"
check "migrate-brew: WARN migration + OK|codex|0.180.0 + no ERROR" \
    "has_row_prefix 'WARN|codex|' && has_row 'OK|codex|0.180.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- 14. Non-preferred npm @openai/codex -> install-first --------------------
C="$TMP_ROOT/migrate-npm"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
make_npm_codex "$C/npm-global" "0.176.0" 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case migrate-npm "$C/npm-global/bin"
EXTRA_INSTALL_SCRIPT=""
check "migrate-npm: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "migrate-npm: install.sh ran BEFORE npm uninstall -g @openai/codex" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$i, \$u) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$i = \$k if \$i < 0 && \$l[\$k] =~ /^install\.sh\$/;
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^npm uninstall -g \@openai\/codex\$/;
    }
    exit((\$i >= 0 && \$u > \$i) ? 0 : 1);
' '$C/order.log'"
check "migrate-npm: old npm codex shim removed" "[ ! -e '$C/npm-global/bin/codex' ]"
check "migrate-npm: WARN migration + OK|codex|0.180.0 + no ERROR" \
    "has_row_prefix 'WARN|codex|' && has_row 'OK|codex|0.180.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- 15. Non-preferred bun @openai/codex -> install-first --------------------
C="$TMP_ROOT/migrate-bun"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
make_bun_codex "$C/bun-home" "0.176.0" 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
EXTRA_BUN_INSTALL="$C/bun-home"
run_case migrate-bun "$C/bun-home/bin"
EXTRA_BUN_INSTALL=""
EXTRA_INSTALL_SCRIPT=""
check "migrate-bun: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "migrate-bun: install.sh ran BEFORE bun remove -g @openai/codex" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$i, \$u) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$i = \$k if \$i < 0 && \$l[\$k] =~ /^install\.sh\$/;
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^bun remove -g \@openai\/codex\$/;
    }
    exit((\$i >= 0 && \$u > \$i) ? 0 : 1);
' '$C/order.log'"
check "migrate-bun: old bun codex shim removed" "[ ! -e '$C/bun-home/bin/codex' ]"
check "migrate-bun: WARN migration + OK|codex|0.180.0 + no ERROR" \
    "has_row_prefix 'WARN|codex|' && has_row 'OK|codex|0.180.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- 16. Migration when standalone install fails -> non-preferred preserved --
C="$TMP_ROOT/migrate-install-fail-keeps-old"
make_installer_script "$C/fake-install.sh" "0.180.0" 1 0
make_npm_codex "$C/npm-global" "0.176.0" 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case migrate-install-fail-keeps-old "$C/npm-global/bin"
EXTRA_INSTALL_SCRIPT=""
check "migrate-install-fail-keeps-old: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "migrate-install-fail-keeps-old: npm uninstall NOT called" \
    "! grep -F 'uninstall' '$C/npm.calls' >/dev/null 2>&1"
check "migrate-install-fail-keeps-old: old npm binary preserved" "[ -x '$C/npm-global/bin/codex' ]"
check "migrate-install-fail-keeps-old: ERROR recorded, no OK" \
    "has_row_prefix 'ERROR|codex|Codex CLI install script failed' && ! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 17. Migration when standalone installs blocked 0.38.0 -> old preserved --
C="$TMP_ROOT/migrate-blocked-keeps-old"
make_installer_script "$C/fake-install.sh" "0.38.0" 0 0
make_npm_codex "$C/npm-global" "0.176.0" 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case migrate-blocked-keeps-old "$C/npm-global/bin"
EXTRA_INSTALL_SCRIPT=""
check "migrate-blocked-keeps-old: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "migrate-blocked-keeps-old: npm uninstall NOT called" \
    "! grep -F 'uninstall' '$C/npm.calls' >/dev/null 2>&1"
check "migrate-blocked-keeps-old: old npm binary preserved" "[ -x '$C/npm-global/bin/codex' ]"
check "migrate-blocked-keeps-old: ERROR blocked version, no OK" \
    "has_row_prefix 'ERROR|codex|blocked version (0.38.0 < 0.39.0)|' && ! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 18. Unknown-source shadow binary -> never deleted, ERROR shadowed -------
C="$TMP_ROOT/unknown-source-shadow"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
make_codex_bin "$C/custom/bin/codex" "0.170.0" "uptodate" "0.170.0" 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case unknown-source-shadow "$C/custom/bin"
EXTRA_INSTALL_SCRIPT=""
check "unknown-source-shadow: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "unknown-source-shadow: unknown binary NOT deleted" "[ -x '$C/custom/bin/codex' ]"
check "unknown-source-shadow: ERROR shadowed recorded" "has_row_prefix 'ERROR|codex|shadowed|'"
check "unknown-source-shadow: ACTION emitted" "has_row_prefix 'ACTION||'"
check "unknown-source-shadow: no false-OK emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

# --- 19. Auth check: logged in (stderr output, empty stdout, exit 0) ---------
C="$TMP_ROOT/auth-logged-in-stderr"
make_standalone_installed "$C" "0.180.0" "uptodate" "0.180.0" 0
run_case auth-logged-in-stderr ""
check "auth-logged-in-stderr: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "auth-logged-in-stderr: codex login status invoked" \
    "grep -Fx 'login status' '$C/codex.calls' >/dev/null 2>&1"
check "auth-logged-in-stderr: stderr text captured in deploy.log" \
    "grep -F 'Logged in using ChatGPT' '$C/logs/deploy.log' >/dev/null 2>&1"
check "auth-logged-in-stderr: OK|codex|0.180.0 and zero WARN/ERROR" \
    "has_row 'OK|codex|0.180.0' && ! grep -E '^(WARN|ERROR|ACTION)\|' '$C/summary' >/dev/null 2>&1"

# --- 20. Auth check: not logged in with GUI capability (DISPLAY=:0) ----------
C="$TMP_ROOT/auth-not-logged-in-stderr"
make_standalone_installed "$C" "0.180.0" "uptodate" "0.180.0" 1
EXTRA_DISPLAY=":0"
run_case auth-not-logged-in-stderr ""
EXTRA_DISPLAY=""
check "auth-not-logged-in-stderr: exit 0 (warning only)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "auth-not-logged-in-stderr: OK|codex|0.180.0 emitted" "has_row 'OK|codex|0.180.0'"
check "auth-not-logged-in-stderr: WARN not authenticated (codex login) emitted" \
    "has_row 'WARN|codex|not authenticated -- run: codex login'"
check "auth-not-logged-in-stderr: ACTION codex login emitted" \
    "has_row 'ACTION||codex login -- authenticate Codex CLI'"
check "auth-not-logged-in-stderr: stderr text captured in deploy.log" \
    "grep -F 'Not logged in' '$C/logs/deploy.log' >/dev/null 2>&1"
check "auth-not-logged-in-stderr: no ERROR rows" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- 20b. Auth check: not logged in headless (no DISPLAY/WAYLAND/open) -------
C="$TMP_ROOT/auth-not-logged-in-headless"
make_standalone_installed "$C" "0.180.0" "uptodate" "0.180.0" 1
run_case auth-not-logged-in-headless ""
check "auth-not-logged-in-headless: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "auth-not-logged-in-headless: recommends codex login --device-auth" \
    "has_row 'WARN|codex|not authenticated -- run: codex login --device-auth' && has_row 'ACTION||codex login --device-auth -- authenticate Codex CLI (headless)'"

# --- 21. Auth check: Linux cloud environment recommends --device-auth --------
if [ "$PLATFORM" = "linux" ]; then
    C="$TMP_ROOT/auth-not-logged-in-cloud"
    make_standalone_installed "$C" "0.180.0" "uptodate" "0.180.0" 1
    EXTRA_AITOOLS_ENV="claude-code-web"
    EXTRA_DISPLAY=":0"
    run_case auth-not-logged-in-cloud ""
    EXTRA_DISPLAY=""
    EXTRA_AITOOLS_ENV=""
    check "auth-not-logged-in-cloud: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "auth-not-logged-in-cloud: recommends codex login --device-auth" \
        "has_row 'WARN|codex|not authenticated -- run: codex login --device-auth' && has_row 'ACTION||codex login --device-auth -- authenticate Codex CLI (headless)'"
else
    printf 'SKIP auth-not-logged-in-cloud (aitools-lib.sh forces local on %s)\n' "$PLATFORM"
    SKIP=$((SKIP + 1))
fi

# --- 22. Dry-run fresh (--dry-run) -------------------------------------------
C="$TMP_ROOT/dryrun-fresh"
make_installer_script "$C/fake-install.sh" "0.180.0" 1 1
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case dryrun-fresh "" --dry-run
EXTRA_INSTALL_SCRIPT=""
check "dryrun-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dryrun-fresh: zero mutations (install.sh not called)" "[ ! -s '$C/install.calls' ]"
check "dryrun-fresh: OK|codex|dry-run: would install" "has_row 'OK|codex|dry-run: would install'"

# --- 23. Dry-run existing (AITOOLS_DRY_RUN=1) --------------------------------
C="$TMP_ROOT/dryrun-existing-env"
make_standalone_installed "$C" "0.180.0" "fail" "0.180.0" 1
EXTRA_DRY_ENV="1"
run_case dryrun-existing-env ""
EXTRA_DRY_ENV=""
check "dryrun-existing-env: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dryrun-existing-env: codex update NOT called" "! grep -Fx 'update' '$C/codex.calls' >/dev/null 2>&1"
check "dryrun-existing-env: OK|codex|dry-run: would upgrade" "has_row 'OK|codex|dry-run: would upgrade'"

# --- 24. Dry-run migrate (--dry-run with npm copy) ---------------------------
C="$TMP_ROOT/dryrun-migrate"
make_installer_script "$C/fake-install.sh" "0.180.0" 1 1
make_npm_codex "$C/npm-global" "0.176.0" 1
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case dryrun-migrate "$C/npm-global/bin" --dry-run
EXTRA_INSTALL_SCRIPT=""
check "dryrun-migrate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dryrun-migrate: zero mutations" \
    "[ ! -s '$C/install.calls' ] && ! grep -F 'uninstall' '$C/npm.calls' >/dev/null 2>&1"
check "dryrun-migrate: OK|codex|dry-run: would migrate" "has_row 'OK|codex|dry-run: would migrate'"

# --- 25. --help -> exit 0, usage, zero mutations, no summary rows ------------
C="$TMP_ROOT/cli-help-long"
make_installer_script "$C/fake-install.sh" "0.180.0" 1 1
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case cli-help-long "" --help
EXTRA_INSTALL_SCRIPT=""
check "cli-help-long: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "cli-help-long: prints usage" "grep -F 'Usage:' '$C/out' >/dev/null 2>&1"
check "cli-help-long: zero mutations" "[ ! -s '$C/install.calls' ]"
check "cli-help-long: no summary rows emitted" "[ ! -s '$C/summary' ]"

# --- 26. -h -> exit 0, usage, zero mutations ---------------------------------
C="$TMP_ROOT/cli-help-short"
make_installer_script "$C/fake-install.sh" "0.180.0" 1 1
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case cli-help-short "" -h
EXTRA_INSTALL_SCRIPT=""
check "cli-help-short: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "cli-help-short: prints usage" "grep -F 'Usage:' '$C/out' >/dev/null 2>&1"
check "cli-help-short: zero mutations" "[ ! -s '$C/install.calls' ]"

# --- 27. Unknown flag -> exit 2, zero mutations ------------------------------
C="$TMP_ROOT/cli-unknown-flag"
make_installer_script "$C/fake-install.sh" "0.180.0" 0 0
EXTRA_INSTALL_SCRIPT="$C/fake-install.sh"
run_case cli-unknown-flag "" --bogus
EXTRA_INSTALL_SCRIPT=""
check "cli-unknown-flag: exit 2" "[ \"\$(cat '$C/rc')\" = 2 ]"
check "cli-unknown-flag: mentions unknown option" "grep -F 'Unknown option: --bogus' '$C/out' >/dev/null 2>&1"
check "cli-unknown-flag: zero mutations" "[ ! -s '$C/install.calls' ]"
check "cli-unknown-flag: no OK row emitted" "! grep -E '^OK\|codex\|' '$C/summary' >/dev/null 2>&1"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
