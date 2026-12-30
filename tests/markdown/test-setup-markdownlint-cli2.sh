#!/usr/bin/env bash
# test-setup-markdownlint-cli2.sh -- isolated-HOME tests for scripts/setup-markdownlint-cli2.sh
#
# Cases (each runs under its own temp HOME, log dir, summary file, and sanitized
# stubbed PATH -- never touches real HOME, host Homebrew, or host npm):
#   macOS (AITOOLS_MDLINT_PLATFORM=macos):
#     mac-fresh                    absent -> brew install, --help exit 2 parsed, OK|0.25.0
#     mac-upgrade-outdated         Homebrew 0.24.1 -> brew upgrade -> OK|0.25.0
#     mac-uptodate                 Homebrew 0.25.0 already installed -> OK|0.25.0, no WARN/ERROR
#     mac-upgrade-fail             Homebrew 0.24.1, brew upgrade fails -> exit 0, WARN + OK|0.24.1
#     mac-migrate-colliding-npm    npm copy at <brew-prefix>/bin -> npm uninstall BEFORE brew install
#     mac-brew-formula-colliding-npm        brew formula installed + colliding npm at <brew-prefix>/bin -> npm uninstall BEFORE brew link
#     mac-brew-formula-colliding-npm-no-npm brew formula + colliding npm, npm absent -> ERROR + ACTION, symlink kept
#     mac-brew-formula-noncolliding-unlinked brew formula unlinked + non-colliding npm -> brew link BEFORE npm uninstall
#     mac-brew-formula-noncolliding-linkfail brew formula unlinked + non-colliding npm, brew link fails -> npm kept, exit 1
#     mac-brew-formula-colliding-upgfail    brew formula + colliding npm, brew upgrade fails -> ERROR, no false-OK
#     mac-migrate-noncolliding-npm npm copy at ~/.npm-global/bin -> brew install BEFORE npm uninstall
#     mac-migrate-brewfail         npm copy at ~/.npm-global/bin, brew install fails -> npm kept, exit 1
#     mac-unknown-shadow           unknown binary earlier on PATH -> not deleted, exit 1, shadowed ERROR+ACTION
#     mac-missing-brew             brew absent -> exit 1, ERROR + ACTION
#     mac-dryrun-fresh             --dry-run absent -> exit 0, dry-run: would install, zero mutations
#     mac-dryrun-existing-env      AITOOLS_DRY_RUN=1 Homebrew -> exit 0, dry-run: would upgrade
#     mac-dryrun-npm               --dry-run npm copy -> exit 0, dry-run: would migrate
#   Linux (AITOOLS_MDLINT_PLATFORM=linux):
#     linux-fresh                  node 22 + npm, absent -> npm install -g @latest, OK|0.25.0
#     linux-upgrade-outdated       existing 0.23.3 -> npm install -g @latest runs -> OK|0.25.0
#     linux-uptodate               existing 0.25.0 -> npm install -g @latest runs -> OK|0.25.0, no WARN
#     linux-upgrade-fail           existing 0.24.1 in npm prefix, npm fails -> exit 0, WARN + OK|0.24.1
#     linux-shadow-install-fail    shadow binary outside npm prefix, npm fails -> exit 1, ERROR + ACTION, no OK
#     linux-shadow                 unknown binary earlier on PATH -> not deleted, exit 1, shadowed ERROR+ACTION
#     linux-missing-node           node absent -> exit 1, ERROR + ACTION, npm not called
#     linux-old-node               node v20.18.0 (< 22) -> exit 1, ERROR + ACTION, npm not called
#     linux-missing-npm            node 22 present, npm absent -> exit 1, ERROR + ACTION
#     linux-eacces                 npm EACCES -> exit 1, ERROR + user-prefix hint (never sudo npm) + ACTION
#     linux-dryrun-fresh           --dry-run absent -> exit 0, dry-run: would install, zero npm calls
#     linux-dryrun-existing-env    AITOOLS_DRY_RUN=1 present -> exit 0, dry-run: would upgrade
#   Cross-cutting:
#     help-exit-0                  --help returning exit 0 (not just 2) also parses bare semver
#     host-default-dryrun          no AITOOLS_MDLINT_PLATFORM override -> uses host AITOOLS_PLATFORM
#     cli-help-long                --help -> exit 0, prints usage, zero mutations
#     cli-help-short               -h -> exit 0, prints usage, zero mutations
#     cli-unknown-flag             unknown flag (--dryrun) -> exit 2, zero mutations
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/markdown/test-setup-markdownlint-cli2.ps1). bash 3.2 compatible.
# Usage: bash tests/markdown/test-setup-markdownlint-cli2.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/markdown/test-setup-markdownlint-cli2.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/markdown/test-setup-markdownlint-cli2.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 37' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-markdownlint-cli2.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
SUITE_START=$(date +%s)

case "$(uname -s)" in
    Darwin) PLATFORM="macos" ;;
    *)      PLATFORM="linux" ;;
esac

# Build a sanitized POSIX system-tools dir so host /usr/bin/node or /usr/bin/npm
# on Linux CI can never leak into missing-node / missing-npm test cases.
SYSBIN="$TMP_ROOT/sysbin"
mkdir -p "$SYSBIN"
for util in bash sh env uname date dirname basename mkdir rm cat tr grep sed perl readlink stat chmod mktemp cp mv ln wc cut tee head tail sort find hostname od ls; do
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
            for f in rc summary order.log brew.calls npm.calls mdlint.calls out; do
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

# make_mdlint_bin <dest_path> <version> [help_exit_code]
# Realistic markdownlint-cli2 stub: --help prints banner and exits 2 (or arg 3);
# --version MUST NEVER be invoked (exits 99 and records violation).
make_mdlint_bin() {
    local dest="$1" ver="$2" help_rc="${3:-2}"
    mkdir -p "$(dirname "$dest")"
    cat > "$dest" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_MDLINT_LOG:-/dev/null}"
for a in "\$@"; do
    if [ "\$a" = "--version" ] || [ "\$a" = "-v" ]; then
        printf 'FATAL: --version must NEVER be invoked on markdownlint-cli2\n' >&2
        exit 99
    fi
done
case "\${1:-}" in
    --help|-h)
        printf 'markdownlint-cli2 v%s (markdownlint v0.42.2)\n' "$ver"
        printf 'https://github.com/DavidAnson/markdownlint-cli2\n'
        exit "$help_rc" ;;
esac
exit 0
EOF
    chmod +x "$dest"
}

# make_brew_installed <brew_prefix> <version> [help_rc]
# Seeds a realistic Homebrew Cellar layout + symlink + formula marker.
make_brew_installed() {
    local prefix="$1" ver="$2" help_rc="${3:-2}"
    mkdir -p "$prefix/bin" "$prefix/Cellar/markdownlint-cli2/$ver/bin" "$prefix/var/formulas"
    make_mdlint_bin "$prefix/Cellar/markdownlint-cli2/$ver/bin/markdownlint-cli2" "$ver" "$help_rc"
    ln -sf "../Cellar/markdownlint-cli2/$ver/bin/markdownlint-cli2" "$prefix/bin/markdownlint-cli2"
    printf '%s\n' "$ver" > "$prefix/var/formulas/markdownlint-cli2"
}

# make_npm_installed <npm_prefix> <version> [help_rc]
# Seeds a realistic global npm layout + symlink under <npm_prefix>/bin.
make_npm_installed() {
    local prefix="$1" ver="$2" help_rc="${3:-2}"
    mkdir -p "$prefix/bin" "$prefix/lib/node_modules/markdownlint-cli2"
    make_mdlint_bin "$prefix/lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs" "$ver" "$help_rc"
    ln -sf "../lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs" "$prefix/bin/markdownlint-cli2"
}

# make_brew_stub <brew_prefix> <target_ver> <install_rc> <upgrade_mode> [help_rc] [link_rc]
# upgrade_mode: "upgrade" | "uptodate" | "fail"
make_brew_stub() {
    local prefix="$1" target_ver="$2" inst_rc="$3" upg_mode="$4" help_rc="${5:-2}" link_rc="${6:-0}"
    mkdir -p "$prefix/bin" "$prefix/var/formulas"
    cat > "$prefix/bin/brew" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BREW_LOG:-/dev/null}"
printf 'brew %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
PREFIX="$prefix"
TARGET_VER="$target_ver"
INST_RC="$inst_rc"
UPG_MODE="$upg_mode"
HELP_RC="$help_rc"
LINK_RC="$link_rc"
case "\${1:-}" in
    --prefix)
        printf '%s\n' "\$PREFIX"
        exit 0 ;;
    list)
        if [ "\${2:-}" = "--formula" ] && [ "\${3:-}" = "markdownlint-cli2" ]; then
            if [ -f "\$PREFIX/var/formulas/markdownlint-cli2" ]; then
                printf 'markdownlint-cli2\n'
                exit 0
            fi
            printf 'Error: No such keg: %s/Cellar/markdownlint-cli2\n' "\$PREFIX" >&2
            exit 1
        fi
        exit 1 ;;
    install)
        if [ "\${2:-}" = "markdownlint-cli2" ]; then
            if [ "\$INST_RC" -ne 0 ]; then
                printf 'Error: brew install markdownlint-cli2 failed (simulated)\n' >&2
                exit "\$INST_RC"
            fi
            if [ -e "\$PREFIX/bin/markdownlint-cli2" ] || [ -L "\$PREFIX/bin/markdownlint-cli2" ]; then
                printf 'Error: The \`brew link\` step did not complete successfully\n' >&2
                printf 'Could not symlink bin/markdownlint-cli2: target already exists\n' >&2
                exit 1
            fi
            mkdir -p "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin"
            cat > "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2" <<'BIN'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_MDLINT_LOG:-/dev/null}"
for a in "\$@"; do
    if [ "\$a" = "--version" ] || [ "\$a" = "-v" ]; then
        printf 'FATAL: --version must NEVER be invoked on markdownlint-cli2\n' >&2
        exit 99
    fi
done
case "\${1:-}" in
    --help|-h)
        printf 'markdownlint-cli2 v__VER__ (markdownlint v0.42.2)\n'
        printf 'https://github.com/DavidAnson/markdownlint-cli2\n'
        exit __HRC__ ;;
esac
exit 0
BIN
            perl -pi -e "s/__VER__/\$TARGET_VER/g; s/__HRC__/\$HELP_RC/g" "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2"
            chmod +x "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2"
            ln -sf "../Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2" "\$PREFIX/bin/markdownlint-cli2"
            printf '%s\n' "\$TARGET_VER" > "\$PREFIX/var/formulas/markdownlint-cli2"
            printf '==> Pouring markdownlint-cli2--%s.all.bottle.tar.gz\n' "\$TARGET_VER"
            exit 0
        fi
        exit 1 ;;
    upgrade)
        if [ "\${2:-}" = "markdownlint-cli2" ]; then
            case "\$UPG_MODE" in
                uptodate)
                    printf 'Warning: markdownlint-cli2 %s already installed\n' "\$TARGET_VER"
                    exit 0 ;;
                fail)
                    printf 'Error: Failure while executing; network timeout\n' >&2
                    exit 1 ;;
                upgrade)
                    mkdir -p "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin"
                    cat > "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2" <<'BIN'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_MDLINT_LOG:-/dev/null}"
for a in "\$@"; do
    if [ "\$a" = "--version" ] || [ "\$a" = "-v" ]; then
        printf 'FATAL: --version must NEVER be invoked on markdownlint-cli2\n' >&2
        exit 99
    fi
done
case "\${1:-}" in
    --help|-h)
        printf 'markdownlint-cli2 v__VER__ (markdownlint v0.42.2)\n'
        printf 'https://github.com/DavidAnson/markdownlint-cli2\n'
        exit __HRC__ ;;
esac
exit 0
BIN
                    perl -pi -e "s/__VER__/\$TARGET_VER/g; s/__HRC__/\$HELP_RC/g" "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2"
                    chmod +x "\$PREFIX/Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2"
                    ln -sf "../Cellar/markdownlint-cli2/\$TARGET_VER/bin/markdownlint-cli2" "\$PREFIX/bin/markdownlint-cli2"
                    printf '%s\n' "\$TARGET_VER" > "\$PREFIX/var/formulas/markdownlint-cli2"
                    printf '==> Upgrading markdownlint-cli2 -> %s\n' "\$TARGET_VER"
                    exit 0 ;;
            esac
        fi
        exit 1 ;;
    link)
        if [ "\${2:-}" = "markdownlint-cli2" ]; then
            if [ "\$LINK_RC" -ne 0 ]; then
                printf 'Error: brew link markdownlint-cli2 failed (simulated)\n' >&2
                exit "\$LINK_RC"
            fi
            if [ -e "\$PREFIX/bin/markdownlint-cli2" ] || [ -L "\$PREFIX/bin/markdownlint-cli2" ]; then
                printf 'Error: Could not symlink bin/markdownlint-cli2\nTarget %s/bin/markdownlint-cli2 already exists.\n' "\$PREFIX" >&2
                exit 1
            fi
            if [ ! -f "\$PREFIX/var/formulas/markdownlint-cli2" ]; then
                printf 'Error: No such keg: %s/Cellar/markdownlint-cli2\n' "\$PREFIX" >&2
                exit 1
            fi
            keg_ver=\$(cat "\$PREFIX/var/formulas/markdownlint-cli2")
            ln -sf "../Cellar/markdownlint-cli2/\$keg_ver/bin/markdownlint-cli2" "\$PREFIX/bin/markdownlint-cli2"
            printf 'Linking %s/Cellar/markdownlint-cli2/%s... 1 symlinks created.\n' "\$PREFIX" "\$keg_ver"
            exit 0
        fi
        exit 1 ;;
esac
exit 0
EOF
    chmod +x "$prefix/bin/brew"
}

# make_node_stub <bin_dir> <version> (e.g. "v22.14.0")
make_node_stub() {
    local bindir="$1" ver="$2"
    mkdir -p "$bindir"
    cat > "$bindir/node" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
    --version|-v) printf '%s\n' "$ver"; exit 0 ;;
esac
exit 0
EOF
    chmod +x "$bindir/node"
}

# make_npm_stub <bin_dir> <npm_prefix> <target_ver> <install_mode> [uninstall_rc] [help_rc]
# install_mode: "ok" | "fail" | "eacces"
make_npm_stub() {
    local bindir="$1" prefix="$2" target_ver="$3" mode="$4" uninst_rc="${5:-0}" help_rc="${6:-2}"
    mkdir -p "$bindir" "$prefix/bin"
    cat > "$bindir/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_NPM_LOG:-/dev/null}"
printf 'npm %s\n' "\$*" >> "\${STUB_ORDER_LOG:-/dev/null}"
PREFIX="$prefix"
TARGET_VER="$target_ver"
MODE="$mode"
UNINST_RC="$uninst_rc"
HELP_RC="$help_rc"
case "\${1:-}" in
    prefix)
        printf '%s\n' "\$PREFIX"
        exit 0 ;;
    config)
        if [ "\${2:-}" = "get" ] && [ "\${3:-}" = "prefix" ]; then
            printf '%s\n' "\$PREFIX"
            exit 0
        fi
        exit 0 ;;
    list)
        if [ -d "\$PREFIX/lib/node_modules/markdownlint-cli2" ]; then
            printf '%s\n└── markdownlint-cli2@%s\n' "\$PREFIX" "\$TARGET_VER"
            exit 0
        fi
        exit 1 ;;
    uninstall)
        if [ "\$UNINST_RC" -ne 0 ]; then
            printf 'npm error uninstall failed (simulated)\n' >&2
            exit "\$UNINST_RC"
        fi
        rm -f "\$PREFIX/bin/markdownlint-cli2"
        rm -rf "\$PREFIX/lib/node_modules/markdownlint-cli2"
        printf 'removed 88 packages in 120ms\n'
        exit 0 ;;
    install)
        case "\$MODE" in
            fail)
                printf 'npm error network request failed\n' >&2
                exit 1 ;;
            eacces)
                printf 'npm error code EACCES\nnpm error syscall mkdir\nnpm error path /usr/lib/node_modules/markdownlint-cli2\nnpm error permission denied\n' >&2
                exit 243 ;;
            ok)
                mkdir -p "\$PREFIX/bin" "\$PREFIX/lib/node_modules/markdownlint-cli2"
                cat > "\$PREFIX/lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs" <<'BIN'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_MDLINT_LOG:-/dev/null}"
for a in "\$@"; do
    if [ "\$a" = "--version" ] || [ "\$a" = "-v" ]; then
        printf 'FATAL: --version must NEVER be invoked on markdownlint-cli2\n' >&2
        exit 99
    fi
done
case "\${1:-}" in
    --help|-h)
        printf 'markdownlint-cli2 v__VER__ (markdownlint v0.42.2)\n'
        printf 'https://github.com/DavidAnson/markdownlint-cli2\n'
        exit __HRC__ ;;
esac
exit 0
BIN
                perl -pi -e "s/__VER__/\$TARGET_VER/g; s/__HRC__/\$HELP_RC/g" "\$PREFIX/lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs"
                chmod +x "\$PREFIX/lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs"
                ln -sf "../lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs" "\$PREFIX/bin/markdownlint-cli2"
                printf 'changed 88 packages in 329ms\n'
                exit 0 ;;
        esac ;;
esac
exit 0
EOF
    chmod +x "$bindir/npm"
}

EXTRA_DRY_ENV=""
EXTRA_PLATFORM_OVERRIDE=""

# run_case <name> <extra_path_prefix> [script_args...]
run_case() {
    local name="$1" extra_path="$2"
    shift 2
    C="$TMP_ROOT/$name"
    mkdir -p "$C/home" "$C/logs" "$C/tmp" "$C/bin"
    : > "$C/summary"
    local run_path="$SYSBIN"
    if [ -n "$extra_path" ]; then
        run_path="${extra_path}:${SYSBIN}"
    fi
    local env_args=()
    env_args+=(HOME="$C/home")
    env_args+=(TMPDIR="$C/tmp")
    env_args+=(PATH="$run_path")
    env_args+=(AITOOLS_LOG_DIR="$C/logs")
    env_args+=(AITOOLS_SUMMARY_FILE="$C/summary")
    env_args+=(STUB_BREW_LOG="$C/brew.calls")
    env_args+=(STUB_NPM_LOG="$C/npm.calls")
    env_args+=(STUB_MDLINT_LOG="$C/mdlint.calls")
    env_args+=(STUB_ORDER_LOG="$C/order.log")
    if [ -n "$EXTRA_PLATFORM_OVERRIDE" ]; then
        env_args+=(AITOOLS_MDLINT_PLATFORM="$EXTRA_PLATFORM_OVERRIDE")
    fi
    if [ -n "$EXTRA_DRY_ENV" ]; then
        env_args+=(AITOOLS_DRY_RUN="$EXTRA_DRY_ENV")
    fi
    env -i "${env_args[@]}" "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

# --- 0. Script presence, exec bit, syntax ------------------------------------
check "setup-markdownlint-cli2.sh exists, is executable, passes syntax check" \
    "[ -f '$SCRIPT' ] && [ -x '$SCRIPT' ] && '$TB' -n '$SCRIPT'"

# =============================================================================
# macOS (Homebrew) test cases
# =============================================================================
EXTRA_PLATFORM_OVERRIDE="macos"

# --- M1. Fresh install via Homebrew ------------------------------------------
C="$TMP_ROOT/mac-fresh"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2
run_case mac-fresh "$C/brew-prefix/bin"
check "mac-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-fresh: brew install markdownlint-cli2 invoked" "grep -Fx 'install markdownlint-cli2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-fresh: --help invoked and --version NEVER invoked" \
    "grep -Fx -- '--help' '$C/mdlint.calls' >/dev/null 2>&1 && ! grep -F -- '--version' '$C/mdlint.calls' >/dev/null 2>&1"
check "mac-fresh: OK|markdownlint-cli2|0.25.0 emitted" "has_row 'OK|markdownlint-cli2|0.25.0'"
check "mac-fresh: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- M2. Already installed via Homebrew (outdated 0.24.1 -> 0.25.0) ----------
C="$TMP_ROOT/mac-upgrade-outdated"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "upgrade" 2
make_brew_installed "$C/brew-prefix" "0.24.1" 2
run_case mac-upgrade-outdated "$C/brew-prefix/bin"
check "mac-upgrade-outdated: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-upgrade-outdated: brew upgrade markdownlint-cli2 invoked" "grep -Fx 'upgrade markdownlint-cli2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-upgrade-outdated: OK|markdownlint-cli2|0.25.0 emitted" "has_row 'OK|markdownlint-cli2|0.25.0'"
check "mac-upgrade-outdated: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- M3. Already installed via Homebrew (up-to-date 0.25.0) ------------------
C="$TMP_ROOT/mac-uptodate"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2
make_brew_installed "$C/brew-prefix" "0.25.0" 2
run_case mac-uptodate "$C/brew-prefix/bin"
check "mac-uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-uptodate: brew upgrade markdownlint-cli2 invoked" "grep -Fx 'upgrade markdownlint-cli2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-uptodate: OK|markdownlint-cli2|0.25.0 emitted" "has_row 'OK|markdownlint-cli2|0.25.0'"
check "mac-uptodate: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- M4. Already installed via Homebrew, brew upgrade fails -> WARN + OK -----
C="$TMP_ROOT/mac-upgrade-fail"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "fail" 2
make_brew_installed "$C/brew-prefix" "0.24.1" 2
run_case mac-upgrade-fail "$C/brew-prefix/bin"
check "mac-upgrade-fail: exit 0 (existing CLI works)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-upgrade-fail: WARN brew upgrade failed" "has_row_prefix 'WARN|markdownlint-cli2|brew upgrade failed'"
check "mac-upgrade-fail: still emits OK|markdownlint-cli2|0.24.1" "has_row 'OK|markdownlint-cli2|0.24.1'"
check "mac-upgrade-fail: no ERROR rows" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- M5. Colliding npm copy at <brew-prefix>/bin -> uninstall BEFORE install -
C="$TMP_ROOT/mac-migrate-colliding-npm"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2
make_npm_stub "$C/brew-prefix/bin" "$C/brew-prefix" "0.24.0" "ok" 0 2
make_npm_installed "$C/brew-prefix" "0.24.0" 2
run_case mac-migrate-colliding-npm "$C/brew-prefix/bin"
check "mac-migrate-colliding-npm: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-migrate-colliding-npm: did NOT misclassify as brew upgrade" \
    "! grep -Fx 'upgrade markdownlint-cli2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-migrate-colliding-npm: npm uninstall ran BEFORE brew install" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$u, \$i) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^npm uninstall -g markdownlint-cli2\$/;
        \$i = \$k if \$i < 0 && \$l[\$k] =~ /^brew install markdownlint-cli2\$/;
    }
    exit((\$u >= 0 && \$i > \$u) ? 0 : 1);
' '$C/order.log'"
check "mac-migrate-colliding-npm: symlink now points to Cellar" \
    "case \"\$(readlink '$C/brew-prefix/bin/markdownlint-cli2')\" in *Cellar/markdownlint-cli2*) true ;; *) false ;; esac"
check "mac-migrate-colliding-npm: WARN migration + OK|0.25.0 + no ERROR" \
    "has_row_prefix 'WARN|markdownlint-cli2|' && has_row 'OK|markdownlint-cli2|0.25.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- M6. Non-colliding npm copy (~/.npm-global/bin) -> brew install FIRST ----
C="$TMP_ROOT/mac-migrate-noncolliding-npm"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2
make_npm_stub "$C/npm-global/bin" "$C/npm-global" "0.24.0" "ok" 0 2
make_npm_installed "$C/npm-global" "0.24.0" 2
run_case mac-migrate-noncolliding-npm "$C/npm-global/bin:$C/brew-prefix/bin"
check "mac-migrate-noncolliding-npm: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-migrate-noncolliding-npm: brew install ran BEFORE npm uninstall (install-first)" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$u, \$i) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$i = \$k if \$i < 0 && \$l[\$k] =~ /^brew install markdownlint-cli2\$/;
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^npm uninstall -g markdownlint-cli2\$/;
    }
    exit((\$i >= 0 && \$u > \$i) ? 0 : 1);
' '$C/order.log'"
check "mac-migrate-noncolliding-npm: old npm symlink removed" "[ ! -e '$C/npm-global/bin/markdownlint-cli2' ]"
check "mac-migrate-noncolliding-npm: WARN migration + OK|0.25.0 + no ERROR" \
    "has_row_prefix 'WARN|markdownlint-cli2|' && has_row 'OK|markdownlint-cli2|0.25.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- M7. Non-colliding npm copy, brew install fails -> npm copy preserved ----
C="$TMP_ROOT/mac-migrate-brewfail"
make_brew_stub "$C/brew-prefix" "0.25.0" 1 "uptodate" 2
make_npm_stub "$C/npm-global/bin" "$C/npm-global" "0.24.0" "ok" 0 2
make_npm_installed "$C/npm-global" "0.24.0" 2
run_case mac-migrate-brewfail "$C/npm-global/bin:$C/brew-prefix/bin"
check "mac-migrate-brewfail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-migrate-brewfail: npm uninstall NOT called on brew install failure" \
    "! grep -F 'uninstall' '$C/npm.calls' >/dev/null 2>&1"
check "mac-migrate-brewfail: old npm binary still intact" "[ -x '$C/npm-global/bin/markdownlint-cli2' ]"
check "mac-migrate-brewfail: ERROR recorded" "has_row_prefix 'ERROR|markdownlint-cli2|brew install failed|'"

# --- M8. Unknown binary shadows Homebrew -> never deleted, ERROR shadowed ----
C="$TMP_ROOT/mac-unknown-shadow"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2
make_mdlint_bin "$C/custom/bin/markdownlint-cli2" "0.20.0" 2
run_case mac-unknown-shadow "$C/custom/bin:$C/brew-prefix/bin"
check "mac-unknown-shadow: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-unknown-shadow: unknown binary NOT deleted" "[ -x '$C/custom/bin/markdownlint-cli2' ]"
check "mac-unknown-shadow: ERROR shadowed recorded" "has_row_prefix 'ERROR|markdownlint-cli2|shadowed|'"
check "mac-unknown-shadow: ACTION emitted" "has_row_prefix 'ACTION||'"
check "mac-unknown-shadow: no false-OK emitted" "! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

# --- M9. Missing brew -> exit 1 + ERROR + ACTION -----------------------------
C="$TMP_ROOT/mac-missing-brew"
run_case mac-missing-brew ""
check "mac-missing-brew: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-missing-brew: ERROR Homebrew not found" "has_row_prefix 'ERROR|markdownlint-cli2|Homebrew not found|'"
check "mac-missing-brew: ACTION emitted" "has_row_prefix 'ACTION||'"

# --- M10/M11/M12. macOS dry-run cases ----------------------------------------
C="$TMP_ROOT/mac-dryrun-fresh"
make_brew_stub "$C/brew-prefix" "0.25.0" 1 "fail" 2
run_case mac-dryrun-fresh "$C/brew-prefix/bin" --dry-run
check "mac-dryrun-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-dryrun-fresh: no brew install/upgrade called" "! grep -E '^(install|upgrade) ' '$C/brew.calls' >/dev/null 2>&1"
check "mac-dryrun-fresh: OK|markdownlint-cli2|dry-run: would install" "has_row 'OK|markdownlint-cli2|dry-run: would install'"

EXTRA_DRY_ENV="1"
C="$TMP_ROOT/mac-dryrun-existing-env"
make_brew_stub "$C/brew-prefix" "0.25.0" 1 "fail" 2
make_brew_installed "$C/brew-prefix" "0.25.0" 2
run_case mac-dryrun-existing-env "$C/brew-prefix/bin"
EXTRA_DRY_ENV=""
check "mac-dryrun-existing-env: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-dryrun-existing-env: no brew upgrade called" "! grep -E '^(install|upgrade) ' '$C/brew.calls' >/dev/null 2>&1"
check "mac-dryrun-existing-env: OK|markdownlint-cli2|dry-run: would upgrade" "has_row 'OK|markdownlint-cli2|dry-run: would upgrade'"

C="$TMP_ROOT/mac-dryrun-npm"
make_brew_stub "$C/brew-prefix" "0.25.0" 1 "fail" 2
make_npm_stub "$C/npm-global/bin" "$C/npm-global" "0.24.0" "fail" 1 2
make_npm_installed "$C/npm-global" "0.24.0" 2
run_case mac-dryrun-npm "$C/npm-global/bin:$C/brew-prefix/bin" --dry-run
check "mac-dryrun-npm: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-dryrun-npm: zero mutations (no install/upgrade/uninstall)" \
    "! grep -E '^(install|upgrade) ' '$C/brew.calls' >/dev/null 2>&1 && ! grep -E '^(install|uninstall) ' '$C/npm.calls' >/dev/null 2>&1"
check "mac-dryrun-npm: OK|markdownlint-cli2|dry-run: would migrate" "has_row 'OK|markdownlint-cli2|dry-run: would migrate'"

# --- M13. Brew formula installed + colliding npm at <brew-prefix>/bin --------
C="$TMP_ROOT/mac-brew-formula-colliding-npm"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2 0
make_brew_installed "$C/brew-prefix" "0.25.0" 2
make_npm_stub "$C/brew-prefix/bin" "$C/brew-prefix" "0.24.0" "ok" 0 2
make_npm_installed "$C/brew-prefix" "0.24.0" 2
run_case mac-brew-formula-colliding-npm "$C/brew-prefix/bin"
check "mac-brew-formula-colliding-npm: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-brew-formula-colliding-npm: npm uninstall ran BEFORE brew link" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$u, \$lk) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^npm uninstall -g markdownlint-cli2\$/;
        \$lk = \$k if \$lk < 0 && \$l[\$k] =~ /^brew link markdownlint-cli2\$/;
    }
    exit((\$u >= 0 && \$lk > \$u) ? 0 : 1);
' '$C/order.log'"
check "mac-brew-formula-colliding-npm: symlink restored to Cellar" \
    "[ -L '$C/brew-prefix/bin/markdownlint-cli2' ] && case \"\$(readlink '$C/brew-prefix/bin/markdownlint-cli2')\" in *Cellar/markdownlint-cli2*) true ;; *) false ;; esac"
check "mac-brew-formula-colliding-npm: WARN migration + OK|0.25.0 + no ERROR" \
    "has_row_prefix 'WARN|markdownlint-cli2|' && has_row 'OK|markdownlint-cli2|0.25.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- M14. Brew formula + colliding npm, npm absent -> ERROR + symlink kept ---
C="$TMP_ROOT/mac-brew-formula-colliding-npm-no-npm"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2 0
make_brew_installed "$C/brew-prefix" "0.25.0" 2
make_npm_installed "$C/brew-prefix" "0.24.0" 2
run_case mac-brew-formula-colliding-npm-no-npm "$C/brew-prefix/bin"
check "mac-brew-formula-colliding-npm-no-npm: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-brew-formula-colliding-npm-no-npm: working npm symlink NOT deleted" "[ -L '$C/brew-prefix/bin/markdownlint-cli2' ]"
check "mac-brew-formula-colliding-npm-no-npm: ERROR + ACTION + no OK" \
    "has_row_prefix 'ERROR|markdownlint-cli2|cannot migrate colliding npm install|' && has_row_prefix 'ACTION||' && ! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

# --- M15. Brew formula unlinked + non-colliding npm -> brew link BEFORE npm uninstall
C="$TMP_ROOT/mac-brew-formula-noncolliding-unlinked"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2 0
make_brew_installed "$C/brew-prefix" "0.25.0" 2
rm -f "$C/brew-prefix/bin/markdownlint-cli2"
make_npm_stub "$C/npm-global/bin" "$C/npm-global" "0.24.0" "ok" 0 2
make_npm_installed "$C/npm-global" "0.24.0" 2
run_case mac-brew-formula-noncolliding-unlinked "$C/npm-global/bin:$C/brew-prefix/bin"
check "mac-brew-formula-noncolliding-unlinked: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-brew-formula-noncolliding-unlinked: brew link ran BEFORE npm uninstall" "perl -e '
    open my \$f, \"<\", \$ARGV[0] or exit 1;
    my @l = <\$f>; close \$f;
    my (\$lk, \$u) = (-1, -1);
    for my \$k (0 .. \$#l) {
        \$lk = \$k if \$lk < 0 && \$l[\$k] =~ /^brew link markdownlint-cli2\$/;
        \$u = \$k if \$u < 0 && \$l[\$k] =~ /^npm uninstall -g markdownlint-cli2\$/;
    }
    exit((\$lk >= 0 && \$u > \$lk) ? 0 : 1);
' '$C/order.log'"
check "mac-brew-formula-noncolliding-unlinked: old npm symlink removed and Cellar linked" \
    "[ ! -e '$C/npm-global/bin/markdownlint-cli2' ] && case \"\$(readlink '$C/brew-prefix/bin/markdownlint-cli2')\" in *Cellar/markdownlint-cli2*) true ;; *) false ;; esac"
check "mac-brew-formula-noncolliding-unlinked: OK|0.25.0 + no ERROR" \
    "has_row 'OK|markdownlint-cli2|0.25.0' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- M16. Brew formula unlinked + non-colliding npm, brew link fails -> npm kept
C="$TMP_ROOT/mac-brew-formula-noncolliding-linkfail"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "uptodate" 2 1
make_brew_installed "$C/brew-prefix" "0.25.0" 2
rm -f "$C/brew-prefix/bin/markdownlint-cli2"
make_npm_stub "$C/npm-global/bin" "$C/npm-global" "0.24.0" "ok" 0 2
make_npm_installed "$C/npm-global" "0.24.0" 2
run_case mac-brew-formula-noncolliding-linkfail "$C/npm-global/bin:$C/brew-prefix/bin"
check "mac-brew-formula-noncolliding-linkfail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-brew-formula-noncolliding-linkfail: npm uninstall NOT called" "! grep -F 'uninstall' '$C/npm.calls' >/dev/null 2>&1"
check "mac-brew-formula-noncolliding-linkfail: existing npm binary preserved" "[ -x '$C/npm-global/bin/markdownlint-cli2' ]"
check "mac-brew-formula-noncolliding-linkfail: ERROR brew link failed + no OK" \
    "has_row_prefix 'ERROR|markdownlint-cli2|brew link failed|' && ! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

# --- M17. Brew formula + colliding npm, brew upgrade fails -> ERROR, no false-OK
C="$TMP_ROOT/mac-brew-formula-colliding-upgfail"
make_brew_stub "$C/brew-prefix" "0.25.0" 0 "fail" 2 0
make_brew_installed "$C/brew-prefix" "0.25.0" 2
make_npm_stub "$C/brew-prefix/bin" "$C/brew-prefix" "0.24.0" "ok" 0 2
make_npm_installed "$C/brew-prefix" "0.24.0" 2
run_case mac-brew-formula-colliding-upgfail "$C/brew-prefix/bin"
check "mac-brew-formula-colliding-upgfail: exit 1 (no false-OK from colliding npm)" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-brew-formula-colliding-upgfail: ERROR brew upgrade failed + no OK" \
    "has_row_prefix 'ERROR|markdownlint-cli2|brew upgrade failed|' && ! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

# =============================================================================
# Linux (Global npm) test cases
# =============================================================================
EXTRA_PLATFORM_OVERRIDE="linux"

# --- L1. Fresh install via npm -----------------------------------------------
C="$TMP_ROOT/linux-fresh"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
run_case linux-fresh "$C/npm-global/bin:$C/tools/bin"
check "linux-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-fresh: npm install -g markdownlint-cli2@latest invoked" \
    "grep -Fx 'install -g markdownlint-cli2@latest' '$C/npm.calls' >/dev/null 2>&1"
check "linux-fresh: --help invoked and --version NEVER invoked" \
    "grep -Fx -- '--help' '$C/mdlint.calls' >/dev/null 2>&1 && ! grep -F -- '--version' '$C/mdlint.calls' >/dev/null 2>&1"
check "linux-fresh: OK|markdownlint-cli2|0.25.0 emitted" "has_row 'OK|markdownlint-cli2|0.25.0'"
check "linux-fresh: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- L2. Already installed outdated (0.23.3 -> 0.25.0) -----------------------
C="$TMP_ROOT/linux-upgrade-outdated"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
make_npm_installed "$C/npm-global" "0.23.3" 2
run_case linux-upgrade-outdated "$C/npm-global/bin:$C/tools/bin"
check "linux-upgrade-outdated: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-upgrade-outdated: npm install -g markdownlint-cli2@latest invoked (no silent skip)" \
    "grep -Fx 'install -g markdownlint-cli2@latest' '$C/npm.calls' >/dev/null 2>&1"
check "linux-upgrade-outdated: OK|markdownlint-cli2|0.25.0 emitted" "has_row 'OK|markdownlint-cli2|0.25.0'"
check "linux-upgrade-outdated: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- L3. Already up-to-date (0.25.0 -> 0.25.0) -------------------------------
C="$TMP_ROOT/linux-uptodate"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
make_npm_installed "$C/npm-global" "0.25.0" 2
run_case linux-uptodate "$C/npm-global/bin:$C/tools/bin"
check "linux-uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-uptodate: npm install -g markdownlint-cli2@latest invoked" \
    "grep -Fx 'install -g markdownlint-cli2@latest' '$C/npm.calls' >/dev/null 2>&1"
check "linux-uptodate: OK|markdownlint-cli2|0.25.0 emitted" "has_row 'OK|markdownlint-cli2|0.25.0'"
check "linux-uptodate: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# --- L4. Upgrade fails while existing CLI still works -> WARN + OK, exit 0 ---
C="$TMP_ROOT/linux-upgrade-fail"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "fail" 0 2
make_npm_installed "$C/npm-global" "0.24.1" 2
run_case linux-upgrade-fail "$C/npm-global/bin:$C/tools/bin"
check "linux-upgrade-fail: exit 0 (existing CLI works)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-upgrade-fail: WARN npm upgrade failed" "has_row_prefix 'WARN|markdownlint-cli2|npm upgrade failed'"
check "linux-upgrade-fail: still emits OK|markdownlint-cli2|0.24.1" "has_row 'OK|markdownlint-cli2|0.24.1'"
check "linux-upgrade-fail: no ERROR rows" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# --- L4b. Shadow binary outside npm prefix + npm install fails -> ERROR, no OK
C="$TMP_ROOT/linux-shadow-install-fail"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "fail" 0 2
make_mdlint_bin "$C/custom/bin/markdownlint-cli2" "0.19.0" 2
run_case linux-shadow-install-fail "$C/custom/bin:$C/npm-global/bin:$C/tools/bin"
check "linux-shadow-install-fail: exit 1 (shadow binary must NOT produce false OK)" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-shadow-install-fail: shadow binary NOT deleted" "[ -x '$C/custom/bin/markdownlint-cli2' ]"
check "linux-shadow-install-fail: ERROR npm install failed + ACTION" \
    "has_row_prefix 'ERROR|markdownlint-cli2|npm install failed|' && has_row_prefix 'ACTION||'"
check "linux-shadow-install-fail: no false-OK emitted" "! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

# --- L5. Non-preferred shadow binary earlier on PATH -> ERROR shadowed -------
C="$TMP_ROOT/linux-shadow"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
make_mdlint_bin "$C/custom/bin/markdownlint-cli2" "0.20.0" 2
run_case linux-shadow "$C/custom/bin:$C/npm-global/bin:$C/tools/bin"
check "linux-shadow: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-shadow: unknown shadow binary NOT deleted" "[ -x '$C/custom/bin/markdownlint-cli2' ]"
check "linux-shadow: ERROR shadowed recorded" "has_row_prefix 'ERROR|markdownlint-cli2|shadowed|'"
check "linux-shadow: ACTION emitted" "has_row_prefix 'ACTION||'"
check "linux-shadow: no false-OK emitted" "! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

# --- L6. Missing node -> exit 1 + ERROR + ACTION -----------------------------
C="$TMP_ROOT/linux-missing-node"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
run_case linux-missing-node "$C/tools/bin"
check "linux-missing-node: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-missing-node: ERROR Node.js not found" "has_row_prefix 'ERROR|markdownlint-cli2|Node.js not found|'"
check "linux-missing-node: npm NOT called" "[ ! -s '$C/npm.calls' ]"
check "linux-missing-node: ACTION emitted" "has_row_prefix 'ACTION||'"

# --- L7. Node < 22 -> exit 1 + ERROR + ACTION --------------------------------
C="$TMP_ROOT/linux-old-node"
make_node_stub "$C/tools/bin" "v20.18.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
run_case linux-old-node "$C/tools/bin"
check "linux-old-node: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-old-node: ERROR Node.js >= 22 required" "has_row_prefix 'ERROR|markdownlint-cli2|Node.js >= 22 required|'"
check "linux-old-node: npm NOT called" "[ ! -s '$C/npm.calls' ]"
check "linux-old-node: ACTION emitted" "has_row_prefix 'ACTION||'"

# --- L8. Missing npm -> exit 1 + ERROR + ACTION ------------------------------
C="$TMP_ROOT/linux-missing-npm"
make_node_stub "$C/tools/bin" "v22.14.0"
run_case linux-missing-npm "$C/tools/bin"
check "linux-missing-npm: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-missing-npm: ERROR npm not found" "has_row_prefix 'ERROR|markdownlint-cli2|npm not found|'"
check "linux-missing-npm: ACTION emitted" "has_row_prefix 'ACTION||'"

# --- L9. Linux EACCES -> user-writable prefix hint (never sudo npm) ----------
C="$TMP_ROOT/linux-eacces"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "eacces" 0 2
run_case linux-eacces "$C/tools/bin"
check "linux-eacces: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-eacces: ERROR npm install failed" "has_row_prefix 'ERROR|markdownlint-cli2|npm install failed|'"
check "linux-eacces: output suggests user-writable npm prefix" "grep -F '.npm-global' '$C/out' >/dev/null 2>&1"
check "linux-eacces: ACTION suggests npm prefix (not sudo npm)" \
    "has_row_prefix 'ACTION||' && grep -F 'prefix' '$C/summary' >/dev/null 2>&1 && ! grep -F 'sudo npm' '$C/summary' >/dev/null 2>&1"

# --- L10/L11. Linux dry-run cases --------------------------------------------
C="$TMP_ROOT/linux-dryrun-fresh"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "fail" 0 2
run_case linux-dryrun-fresh "$C/tools/bin" --dry-run
check "linux-dryrun-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-dryrun-fresh: npm NOT called" "[ ! -s '$C/npm.calls' ]"
check "linux-dryrun-fresh: OK|markdownlint-cli2|dry-run: would install" "has_row 'OK|markdownlint-cli2|dry-run: would install'"

EXTRA_DRY_ENV="1"
C="$TMP_ROOT/linux-dryrun-existing-env"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "fail" 0 2
make_npm_installed "$C/npm-global" "0.25.0" 2
run_case linux-dryrun-existing-env "$C/npm-global/bin:$C/tools/bin"
EXTRA_DRY_ENV=""
check "linux-dryrun-existing-env: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-dryrun-existing-env: npm NOT called" "[ ! -s '$C/npm.calls' ]"
check "linux-dryrun-existing-env: OK|markdownlint-cli2|dry-run: would upgrade" "has_row 'OK|markdownlint-cli2|dry-run: would upgrade'"

# =============================================================================
# Cross-cutting checks
# =============================================================================
# --- X1. --help exit 0 (not just exit 2) also accepted -----------------------
EXTRA_PLATFORM_OVERRIDE="linux"
C="$TMP_ROOT/help-exit-0"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 0
run_case help-exit-0 "$C/npm-global/bin:$C/tools/bin"
check "help-exit-0: exit 0 and OK|markdownlint-cli2|0.25.0" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && has_row 'OK|markdownlint-cli2|0.25.0'"

# --- X2. Host-default platform detection (no AITOOLS_MDLINT_PLATFORM) --------
EXTRA_PLATFORM_OVERRIDE=""
C="$TMP_ROOT/host-default-dryrun"
run_case host-default-dryrun "" --dry-run
check "host-default-dryrun: exit 0 with default AITOOLS_PLATFORM ($PLATFORM)" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && has_row 'OK|markdownlint-cli2|dry-run: would install'"

# --- X3. --help exits 0 with usage and zero mutations ------------------------
EXTRA_PLATFORM_OVERRIDE="macos"
C="$TMP_ROOT/cli-help-long"
make_brew_stub "$C/brew-prefix" "0.25.0" 1 "fail" 2 1
run_case cli-help-long "$C/brew-prefix/bin" --help
check "cli-help-long: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "cli-help-long: prints usage" "grep -F 'Usage:' '$C/out' >/dev/null 2>&1"
check "cli-help-long: zero mutations (brew not called)" "[ ! -s '$C/brew.calls' ]"
check "cli-help-long: no summary rows emitted" "[ ! -s '$C/summary' ]"

# --- X4. -h exits 0 with usage and zero mutations ----------------------------
C="$TMP_ROOT/cli-help-short"
make_brew_stub "$C/brew-prefix" "0.25.0" 1 "fail" 2 1
run_case cli-help-short "$C/brew-prefix/bin" -h
check "cli-help-short: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "cli-help-short: prints usage" "grep -F 'Usage:' '$C/out' >/dev/null 2>&1"
check "cli-help-short: zero mutations (brew not called)" "[ ! -s '$C/brew.calls' ]"

# --- X5. Unknown flag (--dryrun) exits 2 with zero mutations -----------------
EXTRA_PLATFORM_OVERRIDE="linux"
C="$TMP_ROOT/cli-unknown-flag"
make_node_stub "$C/tools/bin" "v22.14.0"
make_npm_stub "$C/tools/bin" "$C/npm-global" "0.25.0" "ok" 0 2
run_case cli-unknown-flag "$C/tools/bin" --dryrun
check "cli-unknown-flag: exit 2" "[ \"\$(cat '$C/rc')\" = 2 ]"
check "cli-unknown-flag: mentions unknown option" "grep -F 'Unknown option: --dryrun' '$C/out' >/dev/null 2>&1"
check "cli-unknown-flag: zero mutations (npm not called)" "[ ! -s '$C/npm.calls' ]"
check "cli-unknown-flag: no OK row emitted" "! grep -E '^OK\|markdownlint-cli2\|' '$C/summary' >/dev/null 2>&1"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
