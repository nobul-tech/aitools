#!/usr/bin/env bash
# test-setup-opencode.sh -- isolated-HOME tests for scripts/setup-opencode.sh.
#
# Cases (each runs under its own temp HOME, log dir, summary file, and stubbed
# PATH -- never touches real HOME, /opt/homebrew, or live OpenCode daemon):
#   help / badflag      --help exits 0; unknown option exits 2
#   mac-dryrun-*        --dry-run and AITOOLS_DRY_RUN=1: exit 0, dry-run rows,
#                       no brew invoked, ~/.opencode never created
#   mac-fresh           fresh macOS install via brew install anomalyco/tap/opencode-v2
#   mac-outdated        existing Homebrew V2 2.6.6 -> brew upgrade -> 2.7.0
#   mac-uptodate        existing Homebrew V2 2.7.0 -> brew upgrade already latest -> OK
#   mac-v1-tap          legacy V1 tap anomalyco/tap/opencode -> uninstall BEFORE install
#   mac-core-collision  lagging homebrew-core opencode -> uninstall BEFORE install
#   mac-curl-shadow     ~/.opencode/bin/opencode shadowing Homebrew -> warn + install-first + remove shadow
#   mac-npm-shadow      npm opencode-ai shadowing Homebrew -> warn + migrate to Homebrew
#   mac-minversion-fail installed version 2.2.5 (< 2.2.6 CVE-2026-154438) -> exit 1 ERROR, no OK
#   mac-semver-numeric  installed version 2.10.0 (>= 2.2.6 numeric, not lexicographic) -> exit 0 OK
#   mac-daemon-stale    running daemon 2.6.7 < CLI 2.7.0 -> non-destructive WARN+ACTION, never restart
#   mac-auth-empty      opencode auth list --format json returns [] -> WARN+ACTION, never auth export
#   mac-nobrew          missing brew -> exit 1 ERROR + ACTION
#   linux-dryrun        AITOOLS_PLATFORM=linux --dry-run -> exit 0, no curl, no ~/.opencode
#   linux-fresh         AITOOLS_PLATFORM=linux fresh curl --no-modify-path + symlink ~/.local/bin/opencode
#   linux-v2-upgrade    existing V2 2.6.6 -> opencode upgrade -> 2.7.0 (no curl)
#   linux-v1-upgrade    existing V1 bare 1.19.6 -> V2 curl --no-modify-path -> 2.7.0
#   linux-uptodate      existing V2 2.7.0 -> opencode upgrade skipped -> exit 0 OK, zero WARN
#   linux-nonpref-*     non-preferred unknown shadow -> ERROR; non-preferred npm -> migrate
#   linux-curl-fail     curl exit 22 -> exit 1 ERROR with stderr, partial script not executed
#   linux-nopath        fresh Linux install with ~/.local/bin not on PATH -> exit 1 ERROR + ACTION
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/opencode/test-setup-opencode.ps1). bash 3.2 compatible.
# Usage: bash tests/opencode/test-setup-opencode.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/opencode/test-setup-opencode.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/opencode/test-setup-opencode.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 35' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-opencode.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
case "$TB" in
    /*) ;;
    *) TB="$(command -v "$TB")" ;;
esac
TMP_ROOT="$(mktemp -d)"
cleanup() { cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
SUITE_START=$(date +%s)

case "$(uname -s)" in
    Darwin) HOST_PLATFORM="macos" ;;
    *)      HOST_PLATFORM="linux" ;;
esac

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
            if [ -f "$C/summary" ]; then
                printf '      | -- summary\n'
                perl -pe 's/\r//g; s/^/      | /' "$C/summary"
            fi
            if [ -f "$C/out" ]; then
                printf '      | -- out\n'
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 25
            fi
        fi
    fi
}

has_row() { # exact summary line
    grep -Fx -- "$1" "$C/summary" >/dev/null 2>&1
}

has_row_prefix() { # substring match in summary
    grep -F -- "$1" "$C/summary" >/dev/null 2>&1
}

# Create a configurable opencode stub binary.
# Args: dest_path version_output daemon_mode auth_mode upgrade_mode
#   daemon_mode:  "match" | "stale:2.6.7" | "stopped" | "err"
#   auth_mode:    "connected" | "empty" | "err"
#   upgrade_mode: "uptodate" | "to:2.7.0" | "fail"
make_opencode_stub() {
    local dest="$1" ver_out="$2" daemon_mode="$3" auth_mode="$4" upgrade_mode="$5"
    local target_ver="${upgrade_mode#to:}"
    local daemon_ver="${daemon_mode#stale:}"
    mkdir -p "$(dirname "$dest")"
    cat > "$dest" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_OPENCODE_LOG:-/dev/null}"
ver_file="\${STUB_OPENCODE_VER_FILE:-}"
cur_ver="$ver_out"
if [ -n "\$ver_file" ] && [ -f "\$ver_file" ]; then
    cur_ver="\$(cat "\$ver_file")"
fi
case "\${1:-}" in
    --version)
        printf '%s\n' "\$cur_ver"
        exit 0 ;;
    upgrade)
        case "$upgrade_mode" in
            uptodate)
                printf 'OpenCode upgrade skipped: 2.7.0 is already installed\n'
                exit 0 ;;
            to:*)
                if [ -n "\$ver_file" ]; then
                    printf 'opencode v%s\n' "$target_ver" > "\$ver_file"
                fi
                printf 'Using method: curl\nFrom 2.6.6 -> %s\n' "$target_ver"
                exit 0 ;;
            fail)
                printf 'error: upgrade network failure\n' >&2
                exit 1 ;;
        esac ;;
    service)
        case "\${2:-}" in
            status)
                case "$daemon_mode" in
                    match)
                        printf 'Status: running\nURL: http://127.0.0.1:49374\nVersion: 2.7.0\n'
                        exit 0 ;;
                    stale:*)
                        printf 'Status: running\nURL: http://127.0.0.1:49374\nVersion: %s\n' "$daemon_ver"
                        exit 0 ;;
                    stopped)
                        printf 'Status: stopped\n'
                        exit 0 ;;
                    err)
                        printf 'service not configured\n' >&2
                        exit 1 ;;
                esac ;;
            restart|stop)
                printf 'FORBIDDEN_DAEMON_MUTATION\n' >&2
                exit 99 ;;
        esac ;;
    auth)
        case "\${2:-}" in
            list)
                case "$auth_mode" in
                    connected)
                        printf '[{"id":"openai","name":"OpenAI","connections":[{"id":"default"}]}]\n'
                        exit 0 ;;
                    empty)
                        printf '[]\n'
                        exit 0 ;;
                    empty_obj)
                        printf '{}\n'
                        exit 0 ;;
                    empty_conns)
                        printf '[{"id":"openai","name":"OpenAI","connections":[]}]\n'
                        exit 0 ;;
                    err)
                        printf 'auth store unreadable\n' >&2
                        exit 1 ;;
                esac ;;
            export)
                printf 'FORBIDDEN_AUTH_EXPORT\n' >&2
                exit 99 ;;
        esac ;;
esac
exit 0
EOF
    chmod +x "$dest"
}

# Seed a Homebrew Cellar/opencode-v2 installation inside a fake brew prefix.
seed_brew_v2() { # brew_prefix version_out daemon_mode auth_mode [ver_num]
    local bp="$1" ver_out="$2" dmode="$3" amode="$4" vnum="${5:-2.7.0}"
    local cellar_bin="$bp/Cellar/opencode-v2/$vnum/bin/opencode"
    make_opencode_stub "$cellar_bin" "$ver_out" "$dmode" "$amode" "uptodate"
    mkdir -p "$bp/bin"
    ln -sf "../Cellar/opencode-v2/$vnum/bin/opencode" "$bp/bin/opencode"
}

# Create a stateful brew stub inside $C/bin/brew.
# Reads state files from $C/brewstate:
#   has_v2, has_v1_tap, has_core, upgrade_mode (uptodate|to:2.7.0|fail),
#   install_ver_out (default: "opencode v2.7.0"), install_vnum (default: "2.7.0"),
#   daemon_mode (default: "match"), auth_mode (default: "connected")
make_brew_stub() { # dest_dir
    cat > "$1/brew" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_BREW_LOG:-/dev/null}"
state="${STUB_BREW_STATE:?}"
bp="${AITOOLS_OPENCODE_BREW_PREFIX:?}"

install_cellar_v2() {
    local vnum="$1" vout="$2" dmode="$3" amode="$4"
    local dver="${dmode#stale:}"
    local cellar_bin="$bp/Cellar/opencode-v2/$vnum/bin/opencode"
    mkdir -p "$(dirname "$cellar_bin")" "$bp/bin"
    cat > "$cellar_bin" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_OPENCODE_LOG:-/dev/null}"
case "\${1:-}" in
    --version) printf '%s\n' "$vout"; exit 0 ;;
    service)
        case "\${2:-}" in
            status)
                case "$dmode" in
                    match) printf 'Status: running\nURL: http://127.0.0.1:49374\nVersion: %s\n' "$vnum"; exit 0 ;;
                    stale:*) printf 'Status: running\nURL: http://127.0.0.1:49374\nVersion: %s\n' "$dver"; exit 0 ;;
                    stopped) printf 'Status: stopped\n'; exit 0 ;;
                    *) exit 1 ;;
                esac ;;
            restart|stop) printf 'FORBIDDEN_DAEMON_MUTATION\n' >&2; exit 99 ;;
        esac ;;
    auth)
        case "\${2:-}" in
            list)
                case "$amode" in
                    empty) printf '[]\n' ;;
                    empty_obj) printf '{}\n' ;;
                    empty_conns) printf '[{"id":"openai","name":"OpenAI","connections":[]}]\n' ;;
                    *) printf '[{"id":"openai","name":"OpenAI","connections":[{"id":"default"}]}]\n' ;;
                esac
                exit 0 ;;
            export) printf 'FORBIDDEN_AUTH_EXPORT\n' >&2; exit 99 ;;
        esac ;;
esac
exit 0
STUB
    chmod +x "$cellar_bin"
    ln -sf "../Cellar/opencode-v2/$vnum/bin/opencode" "$bp/bin/opencode"
}

case "${1:-}" in
    --prefix)
        printf '%s\n' "$bp"
        exit 0 ;;
    list)
        if [ "${2:-}" = "--formula" ]; then
            case "${3:-}" in
                anomalyco/tap/opencode-v2)
                    [ -f "$state/has_v2" ] && { printf 'opencode-v2\n'; exit 0; }
                    printf 'Error: No such keg: %s/Cellar/opencode-v2\n' "$bp" >&2
                    exit 1 ;;
                anomalyco/tap/opencode)
                    [ -f "$state/has_v1_tap" ] && { printf 'opencode\n'; exit 0; }
                    printf 'Error: No such keg: %s/Cellar/opencode\n' "$bp" >&2
                    exit 1 ;;
                opencode)
                    if [ -f "$state/has_core" ] || [ -f "$state/has_v1_tap" ]; then
                        printf 'opencode\n'
                        exit 0
                    fi
                    printf 'Error: No such keg: %s/Cellar/opencode\n' "$bp" >&2
                    exit 1 ;;
            esac
        fi
        exit 1 ;;
    uninstall)
        case "${2:-}" in
            anomalyco/tap/opencode)
                rm -f "$state/has_v1_tap" "$bp/bin/opencode"
                printf 'Uninstalling %s/Cellar/opencode/1.19.6...\n' "$bp"
                exit 0 ;;
            opencode)
                rm -f "$state/has_core" "$state/has_v1_tap" "$bp/bin/opencode"
                printf 'Uninstalling %s/Cellar/opencode/2.5.1...\n' "$bp"
                exit 0 ;;
        esac
        exit 1 ;;
    install)
        if [ "${2:-}" = "anomalyco/tap/opencode-v2" ]; then
            if [ -f "$state/has_v1_tap" ] || [ -f "$state/has_core" ]; then
                printf 'Error: Cannot install anomalyco/tap/opencode-v2 because conflicting formulae are installed: opencode\n' >&2
                exit 1
            fi
            vout="opencode v2.7.0"; [ -f "$state/install_ver_out" ] && vout="$(cat "$state/install_ver_out")"
            vnum="2.7.0"; [ -f "$state/install_vnum" ] && vnum="$(cat "$state/install_vnum")"
            dmode="match"; [ -f "$state/daemon_mode" ] && dmode="$(cat "$state/daemon_mode")"
            amode="connected"; [ -f "$state/auth_mode" ] && amode="$(cat "$state/auth_mode")"
            install_cellar_v2 "$vnum" "$vout" "$dmode" "$amode"
            touch "$state/has_v2"
            printf '==> Pouring opencode-v2--%s.arm64_sequoia.bottle.tar.gz\n' "$vnum"
            exit 0
        fi
        exit 1 ;;
    upgrade)
        if [ "${2:-}" = "anomalyco/tap/opencode-v2" ]; then
            umode="uptodate"; [ -f "$state/upgrade_mode" ] && umode="$(cat "$state/upgrade_mode")"
            case "$umode" in
                uptodate)
                    printf 'Warning: anomalyco/tap/opencode-v2 2.7.0 already installed\n'
                    exit 0 ;;
                to:*)
                    target="${umode#to:}"
                    dmode="match"; [ -f "$state/daemon_mode" ] && dmode="$(cat "$state/daemon_mode")"
                    amode="connected"; [ -f "$state/auth_mode" ] && amode="$(cat "$state/auth_mode")"
                    install_cellar_v2 "$target" "opencode v$target" "$dmode" "$amode"
                    printf '==> Upgrading anomalyco/tap/opencode-v2 2.6.6 -> %s\n' "$target"
                    exit 0 ;;
                fail)
                    printf 'Error: failed to fetch bottle from anomalyco/tap\n' >&2
                    exit 1 ;;
            esac
        fi
        exit 1 ;;
    link)
        if [ "${2:-}" = "anomalyco/tap/opencode-v2" ] || [ "${2:-}" = "opencode-v2" ]; then
            vnum="2.7.0"; [ -f "$state/install_vnum" ] && vnum="$(cat "$state/install_vnum")"
            ln -sf "../Cellar/opencode-v2/$vnum/bin/opencode" "$bp/bin/opencode"
            printf 'Linking %s/Cellar/opencode-v2/%s...\n' "$bp" "$vnum"
            exit 0
        fi
        exit 1 ;;
esac
exit 1
EOF
    chmod +x "$1/brew"
}

# Create a stub curl that downloads a fake OpenCode V2 installer script.
make_curl_stub() { # dest_dir target_ver daemon_mode auth_mode
    local dest="$1" tver="$2" dmode="$3" amode="$4"
    local dver="${dmode#stale:}"
    cat > "$dest/curl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_CURL_LOG:-/dev/null}"
out_file=""
while [ \$# -gt 0 ]; do
    if [ "\$1" = "-o" ] && [ \$# -ge 2 ]; then
        out_file="\$2"
        shift 2
    else
        shift
    fi
done
write_inst() {
    cat <<'INST'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_INSTALLER_ARGS_LOG:-/dev/null}"
mkdir -p "\$HOME/.opencode/bin"
cat > "\$HOME/.opencode/bin/opencode" <<'OC'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_OPENCODE_LOG:-/dev/null}"
case "\${1:-}" in
    --version) printf 'opencode v__TVER__\n'; exit 0 ;;
    upgrade) printf 'OpenCode upgrade skipped: __TVER__ is already installed\n'; exit 0 ;;
    service)
        case "\${2:-}" in
            status)
                case "__DMODE__" in
                    match) printf 'Status: running\nURL: http://127.0.0.1:49374\nVersion: __TVER__\n'; exit 0 ;;
                    stale:*) printf 'Status: running\nURL: http://127.0.0.1:49374\nVersion: __DVER__\n'; exit 0 ;;
                    stopped) printf 'Status: stopped\n'; exit 0 ;;
                    *) exit 1 ;;
                esac ;;
            restart|stop) printf 'FORBIDDEN_DAEMON_MUTATION\n' >&2; exit 99 ;;
        esac ;;
    auth)
        case "\${2:-}" in
            list)
                if [ "__AMODE__" = "empty" ]; then
                    printf '[]\n'
                else
                    printf '[{"id":"openai","name":"OpenAI","connections":[{"id":"default"}]}]\n'
                fi
                exit 0 ;;
            export) printf 'FORBIDDEN_AUTH_EXPORT\n' >&2; exit 99 ;;
        esac ;;
esac
exit 0
OC
chmod +x "\$HOME/.opencode/bin/opencode"
printf 'Installed opencode v__TVER__ to %s/.opencode/bin/opencode\n' "\$HOME"
INST
}
if [ -n "\$out_file" ]; then
    write_inst | perl -pe "s/__TVER__/$tver/g; s/__DMODE__/$dmode/g; s/__DVER__/$dver/g; s/__AMODE__/$amode/g" > "\$out_file"
else
    write_inst | perl -pe "s/__TVER__/$tver/g; s/__DMODE__/$dmode/g; s/__DVER__/$dver/g; s/__AMODE__/$amode/g"
fi
exit 0
EOF
    chmod +x "$dest/curl"
}

# run_case <name> <target_platform> <extra_path_before> <extra_path_after> [script_args...]
# Runs setup-opencode.sh under clean env -i with isolated HOME, log dir, summary file,
# and stubbed PATH. Host /opt/homebrew/bin and real ~/.local/bin are excluded.
EXTRA_DRY_ENV=""
EXTRA_INSTALL_URL=""
EXTRA_VER_FILE=""
run_case() {
    local name="$1" plat="$2" pre_path="$3" post_path="$4"
    shift 4
    C="$TMP_ROOT/$name"
    mkdir -p "$C/home" "$C/logs" "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
    : > "$C/summary"
    local run_path="$C/bin:/usr/bin:/bin"
    if [ -n "$pre_path" ]; then
        run_path="$pre_path:$run_path"
    fi
    if [ -n "$post_path" ]; then
        run_path="$run_path:$post_path"
    fi
    local env_args=()
    env_args+=(HOME="$C/home")
    env_args+=(PATH="$run_path")
    env_args+=(AITOOLS_PLATFORM="$plat")
    env_args+=(AITOOLS_LOG_DIR="$C/logs")
    env_args+=(AITOOLS_SUMMARY_FILE="$C/summary")
    env_args+=(AITOOLS_OPENCODE_BREW_PREFIX="$C/brewprefix")
    env_args+=(STUB_BREW_STATE="$C/brewstate")
    env_args+=(STUB_BREW_LOG="$C/brew.calls")
    env_args+=(STUB_CURL_LOG="$C/curl.calls")
    env_args+=(STUB_NPM_LOG="$C/npm.calls")
    env_args+=(STUB_OPENCODE_LOG="$C/opencode.calls")
    env_args+=(STUB_INSTALLER_ARGS_LOG="$C/installer.args")
    if [ -n "$EXTRA_DRY_ENV" ]; then
        env_args+=(AITOOLS_DRY_RUN="$EXTRA_DRY_ENV")
    fi
    if [ -n "$EXTRA_INSTALL_URL" ]; then
        env_args+=(AITOOLS_OPENCODE_INSTALL_URL="$EXTRA_INSTALL_URL")
    fi
    if [ -n "$EXTRA_VER_FILE" ]; then
        env_args+=(STUB_OPENCODE_VER_FILE="$EXTRA_VER_FILE")
    fi
    env -i "${env_args[@]}" "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

# ==============================================================================
# 1. CLI flags: --help and unknown flag
# ==============================================================================
run_case help macos "" "" --help
check "help: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "help: mentions setup-opencode.sh and --dry-run" "grep -F 'setup-opencode.sh' '$C/out' >/dev/null 2>&1 && grep -F -- '--dry-run' '$C/out' >/dev/null 2>&1"

run_case badflag macos "" "" --bogus-flag
check "badflag: exit 2" "[ \"\$(cat '$C/rc')\" = 2 ]"

# ==============================================================================
# 2. macOS dry-run (--dry-run and AITOOLS_DRY_RUN=1)
# ==============================================================================
C="$TMP_ROOT/mac-dryrun-flag"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
run_case mac-dryrun-flag macos "$C/brewprefix/bin" "" --dry-run
check "mac-dryrun-flag: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-dryrun-flag: OK dry-run would install" "has_row 'OK|opencode|dry-run: would install'"
check "mac-dryrun-flag: brew install NOT called" "! grep -E '^(install|upgrade|uninstall) ' '$C/brew.calls' >/dev/null 2>&1"
check "mac-dryrun-flag: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

C="$TMP_ROOT/mac-dryrun-env"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
seed_brew_v2 "$C/brewprefix" "opencode v2.6.6" "match" "connected" "2.6.6"
touch "$C/brewstate/has_v2"
EXTRA_DRY_ENV="1"
run_case mac-dryrun-env macos "$C/brewprefix/bin" ""
EXTRA_DRY_ENV=""
check "mac-dryrun-env: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-dryrun-env: OK dry-run would upgrade" "has_row 'OK|opencode|dry-run: would upgrade'"
check "mac-dryrun-env: brew upgrade NOT called" "! grep -E '^(install|upgrade|uninstall) ' '$C/brew.calls' >/dev/null 2>&1"
check "mac-dryrun-env: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

# ==============================================================================
# 3. macOS fresh install (anomalyco/tap/opencode-v2)
# ==============================================================================
C="$TMP_ROOT/mac-fresh"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
run_case mac-fresh macos "$C/brewprefix/bin" ""
check "mac-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-fresh: brew install anomalyco/tap/opencode-v2 called" "grep -Fx 'install anomalyco/tap/opencode-v2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-fresh: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "mac-fresh: zero WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"
check "mac-fresh: auth list --format json invoked" "grep -Fx 'auth list --format json' '$C/opencode.calls' >/dev/null 2>&1"
check "mac-fresh: auth export NEVER invoked" "! grep -F 'auth export' '$C/opencode.calls' >/dev/null 2>&1"
check "mac-fresh: service status invoked" "grep -Fx 'service status' '$C/opencode.calls' >/dev/null 2>&1"
check "mac-fresh: service restart/stop NEVER invoked" "! grep -E '^service (restart|stop)' '$C/opencode.calls' >/dev/null 2>&1"
check "mac-fresh: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

# ==============================================================================
# 4. macOS outdated Homebrew V2 (2.6.6 -> 2.7.0)
# ==============================================================================
C="$TMP_ROOT/mac-outdated"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
seed_brew_v2 "$C/brewprefix" "opencode v2.6.6" "match" "connected" "2.6.6"
touch "$C/brewstate/has_v2"
printf 'to:2.7.0\n' > "$C/brewstate/upgrade_mode"
run_case mac-outdated macos "$C/brewprefix/bin" ""
check "mac-outdated: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-outdated: brew upgrade anomalyco/tap/opencode-v2 called" "grep -Fx 'upgrade anomalyco/tap/opencode-v2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-outdated: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "mac-outdated: zero WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"
check "mac-outdated: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

# ==============================================================================
# 5. macOS already up-to-date Homebrew V2 (2.7.0)
# ==============================================================================
C="$TMP_ROOT/mac-uptodate"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
seed_brew_v2 "$C/brewprefix" "opencode v2.7.0" "match" "connected" "2.7.0"
touch "$C/brewstate/has_v2"
printf 'uptodate\n' > "$C/brewstate/upgrade_mode"
run_case mac-uptodate macos "$C/brewprefix/bin" ""
check "mac-uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-uptodate: brew upgrade anomalyco/tap/opencode-v2 called" "grep -Fx 'upgrade anomalyco/tap/opencode-v2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-uptodate: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "mac-uptodate: zero WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"
check "mac-uptodate: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

# ==============================================================================
# 6. macOS legacy V1 tap collision (anomalyco/tap/opencode -> opencode-v2)
# ==============================================================================
C="$TMP_ROOT/mac-v1-tap"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
make_opencode_stub "$C/brewprefix/Cellar/opencode/1.19.6/bin/opencode" "1.19.6" "stopped" "connected" "fail"
ln -sf "../Cellar/opencode/1.19.6/bin/opencode" "$C/brewprefix/bin/opencode"
touch "$C/brewstate/has_v1_tap"
run_case mac-v1-tap macos "$C/brewprefix/bin" ""
check "mac-v1-tap: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-v1-tap: uninstalled V1 tap before installing V2" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$u = index(\$t, \"uninstall anomalyco/tap/opencode\");
    my \$i = index(\$t, \"install anomalyco/tap/opencode-v2\");
    exit((\$u >= 0 && \$i > \$u) ? 0 : 1);
' '$C/brew.calls'"
check "mac-v1-tap: emitted migration WARN" "has_row_prefix 'WARN|opencode|'"
check "mac-v1-tap: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "mac-v1-tap: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

# ==============================================================================
# 7. macOS lagging homebrew-core opencode collision -> opencode-v2
# ==============================================================================
C="$TMP_ROOT/mac-core-collision"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
make_opencode_stub "$C/brewprefix/Cellar/opencode/2.5.1/bin/opencode" "opencode v2.5.1" "stopped" "connected" "fail"
ln -sf "../Cellar/opencode/2.5.1/bin/opencode" "$C/brewprefix/bin/opencode"
touch "$C/brewstate/has_core"
run_case mac-core-collision macos "$C/brewprefix/bin" ""
check "mac-core-collision: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-core-collision: uninstalled homebrew-core opencode before installing V2" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$u = index(\$t, \"uninstall opencode\");
    my \$i = index(\$t, \"install anomalyco/tap/opencode-v2\");
    exit((\$u >= 0 && \$i > \$u) ? 0 : 1);
' '$C/brew.calls'"
check "mac-core-collision: emitted migration WARN" "has_row_prefix 'WARN|opencode|'"
check "mac-core-collision: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "mac-core-collision: ~/.opencode never created" "[ ! -e '$C/home/.opencode' ]"

# ==============================================================================
# 8. macOS curl install (~/.opencode/bin/opencode) shadowing Homebrew
# ==============================================================================
C="$TMP_ROOT/mac-curl-shadow"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate" "$C/home/.opencode/bin"
make_brew_stub "$C/bin"
make_opencode_stub "$C/home/.opencode/bin/opencode" "opencode v2.6.6" "stopped" "connected" "uptodate"
run_case mac-curl-shadow macos "$C/home/.opencode/bin:$C/brewprefix/bin" ""
check "mac-curl-shadow: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-curl-shadow: emitted explicit curl shadow WARN" "has_row_prefix 'WARN|opencode|' && grep -F '.opencode/bin/opencode' '$C/summary' >/dev/null 2>&1"
check "mac-curl-shadow: installed anomalyco/tap/opencode-v2" "grep -Fx 'install anomalyco/tap/opencode-v2' '$C/brew.calls' >/dev/null 2>&1"
check "mac-curl-shadow: removed shadowing curl binary after brew verified" "[ ! -e '$C/home/.opencode/bin/opencode' ]"
check "mac-curl-shadow: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"

# ==============================================================================
# 9. macOS npm shadowing (opencode-ai) -> migrate to Homebrew V2
# ==============================================================================
C="$TMP_ROOT/mac-npm-shadow"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate" "$C/npmprefix/bin" "$C/npmprefix/lib/node_modules/opencode-ai/bin"
make_brew_stub "$C/bin"
make_opencode_stub "$C/npmprefix/lib/node_modules/opencode-ai/bin/opencode" "1.19.6" "stopped" "connected" "fail"
ln -sf "../lib/node_modules/opencode-ai/bin/opencode" "$C/npmprefix/bin/opencode"
cat > "$C/bin/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_NPM_LOG:-/dev/null}"
case "\$*" in
    "prefix -g") printf '%s\n' "$C/npmprefix"; exit 0 ;;
    "list -g --depth=0 opencode-ai") printf 'opencode-ai@1.19.6\n'; exit 0 ;;
    "list -g --depth=0 @opencode/cli") exit 1 ;;
    "uninstall -g opencode-ai")
        rm -f "$C/npmprefix/bin/opencode"
        printf 'removed 1 package\n'
        exit 0 ;;
esac
exit 1
EOF
chmod +x "$C/bin/npm"
run_case mac-npm-shadow macos "$C/npmprefix/bin:$C/brewprefix/bin" ""
check "mac-npm-shadow: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-npm-shadow: emitted explicit npm shadow WARN" "has_row_prefix 'WARN|opencode|' && grep -F 'npm' '$C/summary' >/dev/null 2>&1"
check "mac-npm-shadow: installed Homebrew V2 and uninstalled npm opencode-ai" "grep -Fx 'install anomalyco/tap/opencode-v2' '$C/brew.calls' >/dev/null 2>&1 && grep -Fx 'uninstall -g opencode-ai' '$C/npm.calls' >/dev/null 2>&1"
check "mac-npm-shadow: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"

# ==============================================================================
# 10. Security minimum version (CVE-2026-154438: minVersion 2.2.6) & semver math
# ==============================================================================
C="$TMP_ROOT/mac-minversion-fail"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf 'opencode v2.2.5\n' > "$C/brewstate/install_ver_out"
printf '2.2.5\n' > "$C/brewstate/install_vnum"
run_case mac-minversion-fail macos "$C/brewprefix/bin" ""
check "mac-minversion-fail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-minversion-fail: ERROR mentions 2.2.6 and CVE-2026-154438" "has_row_prefix 'ERROR|opencode|' && grep -F '2.2.6' '$C/summary' >/dev/null 2>&1 && grep -F 'CVE-2026-154438' '$C/summary' >/dev/null 2>&1"
check "mac-minversion-fail: no OK row emitted" "! grep -E '^OK\|opencode\|' '$C/summary' >/dev/null 2>&1"

C="$TMP_ROOT/mac-semver-numeric"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf 'opencode v2.10.0\n' > "$C/brewstate/install_ver_out"
printf '2.10.0\n' > "$C/brewstate/install_vnum"
run_case mac-semver-numeric macos "$C/brewprefix/bin" ""
check "mac-semver-numeric: exit 0 (2.10.0 >= 2.2.6)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-semver-numeric: OK 2.10.0" "has_row 'OK|opencode|2.10.0'"
check "mac-semver-numeric: zero ERROR" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

# ==============================================================================
# 11. Non-destructive shared daemon notice (running 2.6.7 < CLI 2.7.0)
# ==============================================================================
C="$TMP_ROOT/mac-daemon-stale"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf 'stale:2.6.7\n' > "$C/brewstate/daemon_mode"
run_case mac-daemon-stale macos "$C/brewprefix/bin" ""
check "mac-daemon-stale: exit 0 (warning only)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-daemon-stale: OK 2.7.0 still emitted" "has_row 'OK|opencode|2.7.0'"
check "mac-daemon-stale: WARN mentions 2.6.7 and opencode service restart" "has_row_prefix 'WARN|opencode|' && grep -F '2.6.7' '$C/summary' >/dev/null 2>&1 && grep -F 'opencode service restart' '$C/summary' >/dev/null 2>&1"
check "mac-daemon-stale: ACTION advises opencode service restart" "has_row_prefix 'ACTION||' && grep -F 'opencode service restart' '$C/summary' >/dev/null 2>&1"
check "mac-daemon-stale: NEVER ran service restart or stop" "! grep -E '^service (restart|stop)' '$C/opencode.calls' >/dev/null 2>&1"

# ==============================================================================
# 12. Read-only auth check: empty [] -> WARN + ACTION, never auth export
# ==============================================================================
C="$TMP_ROOT/mac-auth-empty"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf 'empty\n' > "$C/brewstate/auth_mode"
run_case mac-auth-empty macos "$C/brewprefix/bin" ""
check "mac-auth-empty: exit 0 (warning only)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-auth-empty: OK 2.7.0 still emitted" "has_row 'OK|opencode|2.7.0'"
check "mac-auth-empty: WARN advises opencode auth login" "has_row_prefix 'WARN|opencode|not authenticated -- run: opencode auth login'"
check "mac-auth-empty: ACTION advises opencode auth login" "has_row_prefix 'ACTION||opencode auth login'"
check "mac-auth-empty: auth export NEVER invoked" "! grep -F 'auth export' '$C/opencode.calls' >/dev/null 2>&1"

# ==============================================================================
# 13. macOS missing Homebrew
# ==============================================================================
run_case mac-nobrew macos "" ""
check "mac-nobrew: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-nobrew: ERROR Homebrew not found" "has_row_prefix 'ERROR|opencode|Homebrew not found|'"
check "mac-nobrew: ACTION install Homebrew" "has_row_prefix 'ACTION||Install Homebrew'"

# ==============================================================================
# 14. Linux dry-run (AITOOLS_PLATFORM=linux)
# ==============================================================================
C="$TMP_ROOT/linux-dryrun"
mkdir -p "$C/bin"
printf '#!/usr/bin/env bash\necho "SHOULD NOT RUN" >&2; exit 99\n' > "$C/bin/curl"
chmod +x "$C/bin/curl"
run_case linux-dryrun linux "$C/home/.local/bin" "" --dry-run
check "linux-dryrun: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-dryrun: OK dry-run would install" "has_row 'OK|opencode|dry-run: would install'"
check "linux-dryrun: ~/.opencode NOT created" "[ ! -e '$C/home/.opencode' ]"
check "linux-dryrun: ~/.local/bin/opencode NOT created" "[ ! -e '$C/home/.local/bin/opencode' ]"

# ==============================================================================
# 15. Linux fresh install via curl --no-modify-path + symlink ~/.local/bin/opencode
# ==============================================================================
C="$TMP_ROOT/linux-fresh"
mkdir -p "$C/bin" "$C/home/.local/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
EXTRA_INSTALL_URL="https://example.invalid/v2/install"
run_case linux-fresh linux "$C/home/.local/bin" ""
EXTRA_INSTALL_URL=""
check "linux-fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-fresh: curl downloaded override URL with -o" "grep -F 'https://example.invalid/v2/install' '$C/curl.calls' >/dev/null 2>&1 && grep -F -- '-o ' '$C/curl.calls' >/dev/null 2>&1"
check "linux-fresh: installer ran with --no-modify-path" "grep -Fx -- '--no-modify-path' '$C/installer.args' >/dev/null 2>&1"
check "linux-fresh: symlink ~/.local/bin/opencode -> ~/.opencode/bin/opencode" "[ -L '$C/home/.local/bin/opencode' ] && [ \"\$(readlink '$C/home/.local/bin/opencode')\" = '$C/home/.opencode/bin/opencode' ]"
check "linux-fresh: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "linux-fresh: zero WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# ==============================================================================
# 16. Linux V2 rerun upgrade (2.6.6 -> 2.7.0 via opencode upgrade, no curl)
# ==============================================================================
C="$TMP_ROOT/linux-v2-upgrade"
mkdir -p "$C/bin" "$C/home/.opencode/bin" "$C/home/.local/bin"
printf '#!/usr/bin/env bash\necho "curl should not run on V2 upgrade" >&2; exit 99\n' > "$C/bin/curl"
chmod +x "$C/bin/curl"
printf 'opencode v2.6.6\n' > "$C/ver.state"
make_opencode_stub "$C/home/.opencode/bin/opencode" "opencode v2.6.6" "match" "connected" "to:2.7.0"
ln -sf "$C/home/.opencode/bin/opencode" "$C/home/.local/bin/opencode"
EXTRA_VER_FILE="$C/ver.state"
run_case linux-v2-upgrade linux "$C/home/.local/bin" ""
EXTRA_VER_FILE=""
check "linux-v2-upgrade: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-v2-upgrade: opencode upgrade invoked" "grep -Fx 'upgrade' '$C/opencode.calls' >/dev/null 2>&1"
check "linux-v2-upgrade: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "linux-v2-upgrade: zero WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# ==============================================================================
# 17. Linux V1 major upgrade (bare 1.19.6 -> V2 curl installer --no-modify-path)
# ==============================================================================
C="$TMP_ROOT/linux-v1-upgrade"
mkdir -p "$C/bin" "$C/home/.opencode/bin" "$C/home/.local/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
make_opencode_stub "$C/home/.opencode/bin/opencode" "1.19.6" "stopped" "connected" "fail"
ln -sf "$C/home/.opencode/bin/opencode" "$C/home/.local/bin/opencode"
run_case linux-v1-upgrade linux "$C/home/.local/bin" ""
check "linux-v1-upgrade: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-v1-upgrade: V2 curl installer invoked with --no-modify-path" "grep -F 'https://opencode.ai/v2/install' '$C/curl.calls' >/dev/null 2>&1 && grep -Fx -- '--no-modify-path' '$C/installer.args' >/dev/null 2>&1"
check "linux-v1-upgrade: symlink ~/.local/bin/opencode intact" "[ -L '$C/home/.local/bin/opencode' ] && [ \"\$(readlink '$C/home/.local/bin/opencode')\" = '$C/home/.opencode/bin/opencode' ]"
check "linux-v1-upgrade: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"

# ==============================================================================
# 18. Linux already up-to-date V2 (2.7.0)
# ==============================================================================
C="$TMP_ROOT/linux-uptodate"
mkdir -p "$C/bin" "$C/home/.opencode/bin" "$C/home/.local/bin"
make_opencode_stub "$C/home/.opencode/bin/opencode" "opencode v2.7.0" "match" "connected" "uptodate"
ln -sf "$C/home/.opencode/bin/opencode" "$C/home/.local/bin/opencode"
run_case linux-uptodate linux "$C/home/.local/bin" ""
check "linux-uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-uptodate: opencode upgrade invoked" "grep -Fx 'upgrade' '$C/opencode.calls' >/dev/null 2>&1"
check "linux-uptodate: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"
check "linux-uptodate: zero WARN or ERROR" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

# ==============================================================================
# 19. Linux non-preferred unknown binary shadowing -> ERROR (never silent false-OK)
# ==============================================================================
C="$TMP_ROOT/linux-nonpref-shadow"
mkdir -p "$C/bin" "$C/custom/bin" "$C/home/.local/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
make_opencode_stub "$C/custom/bin/opencode" "opencode v2.6.6" "stopped" "connected" "fail"
run_case linux-nonpref-shadow linux "$C/custom/bin:$C/home/.local/bin" ""
check "linux-nonpref-shadow: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-nonpref-shadow: emitted non-preferred WARN" "has_row_prefix 'WARN|opencode|'"
check "linux-nonpref-shadow: ERROR shadowed (never silent false-OK)" "has_row_prefix 'ERROR|opencode|shadowed|'"
check "linux-nonpref-shadow: unknown binary NOT deleted" "[ -x '$C/custom/bin/opencode' ]"
check "linux-nonpref-shadow: no OK row emitted" "! grep -E '^OK\|opencode\|' '$C/summary' >/dev/null 2>&1"

# ==============================================================================
# 20. Linux non-preferred npm @opencode/cli -> migrate install-first to curl V2
# ==============================================================================
C="$TMP_ROOT/linux-nonpref-npm"
mkdir -p "$C/bin" "$C/npmprefix/bin" "$C/npmprefix/lib/node_modules/@opencode/cli/bin" "$C/home/.local/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
make_opencode_stub "$C/npmprefix/lib/node_modules/@opencode/cli/bin/opencode" "opencode v2.6.6" "stopped" "connected" "fail"
ln -sf "../lib/node_modules/@opencode/cli/bin/opencode" "$C/npmprefix/bin/opencode"
cat > "$C/bin/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_NPM_LOG:-/dev/null}"
case "\$*" in
    "prefix -g") printf '%s\n' "$C/npmprefix"; exit 0 ;;
    "list -g --depth=0 @opencode/cli") printf '@opencode/cli@2.6.6\n'; exit 0 ;;
    "list -g --depth=0 opencode-ai") exit 1 ;;
    "uninstall -g @opencode/cli")
        rm -f "$C/npmprefix/bin/opencode"
        printf 'removed 1 package\n'
        exit 0 ;;
esac
exit 1
EOF
chmod +x "$C/bin/npm"
run_case linux-nonpref-npm linux "$C/npmprefix/bin:$C/home/.local/bin" ""
check "linux-nonpref-npm: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-nonpref-npm: emitted non-preferred WARN" "has_row_prefix 'WARN|opencode|'"
check "linux-nonpref-npm: ran V2 curl installer and uninstalled npm @opencode/cli" "grep -F 'opencode.ai/v2/install' '$C/curl.calls' >/dev/null 2>&1 && grep -Fx 'uninstall -g @opencode/cli' '$C/npm.calls' >/dev/null 2>&1"
check "linux-nonpref-npm: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"

# ==============================================================================
# 21. Linux curl download failure (never execute partial download)
# ==============================================================================
C="$TMP_ROOT/linux-curl-fail"
mkdir -p "$C/bin" "$C/home/.local/bin"
cat > "$C/bin/curl" <<'EOF'
#!/usr/bin/env bash
out_file=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ] && [ $# -ge 2 ]; then out_file="$2"; shift 2; else shift; fi
done
if [ -n "$out_file" ]; then printf 'touch "$HOME/SHOULD_NOT_RUN"\n' > "$out_file"; fi
printf 'curl: (22) The requested URL returned error: 404\n' >&2
exit 22
EOF
chmod +x "$C/bin/curl"
run_case linux-curl-fail linux "$C/home/.local/bin" ""
check "linux-curl-fail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-curl-fail: ERROR includes 404 stderr" "has_row_prefix 'ERROR|opencode|' && grep -F '404' '$C/summary' >/dev/null 2>&1"
check "linux-curl-fail: partial script NOT executed" "[ ! -e '$C/home/SHOULD_NOT_RUN' ]"

# ==============================================================================
# 22. Linux fresh install when ~/.local/bin is NOT on PATH
# ==============================================================================
C="$TMP_ROOT/linux-nopath"
mkdir -p "$C/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
run_case linux-nopath linux "" ""
check "linux-nopath: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-nopath: ERROR installed but not on PATH" "has_row_prefix 'ERROR|opencode|installed but not on PATH|'"
check "linux-nopath: ACTION add ~/.local/bin to PATH" "has_row_prefix 'ACTION||Add ~/.local/bin to PATH'"

# ==============================================================================
# 23. Bash 5 TB resolution: TB must be an absolute path so env -i honors it
# ==============================================================================
C=""
check "harness: TB is resolved to an absolute path ($TB)" "case '$TB' in /*) true ;; *) false ;; esac"

# ==============================================================================
# 24. macOS simultaneous curl + npm shadow -> cleans BOTH shadows in one pass
# ==============================================================================
C="$TMP_ROOT/mac-dual-shadow"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate" "$C/home/.opencode/bin" "$C/npmprefix/bin" "$C/npmprefix/lib/node_modules/opencode-ai/bin"
make_brew_stub "$C/bin"
make_opencode_stub "$C/home/.opencode/bin/opencode" "opencode v2.6.6" "stopped" "connected" "uptodate"
make_opencode_stub "$C/npmprefix/lib/node_modules/opencode-ai/bin/opencode" "1.19.6" "stopped" "connected" "fail"
ln -sf "../lib/node_modules/opencode-ai/bin/opencode" "$C/npmprefix/bin/opencode"
cat > "$C/bin/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_NPM_LOG:-/dev/null}"
case "\$*" in
    "prefix -g") printf '%s\n' "$C/npmprefix"; exit 0 ;;
    "list -g --depth=0 opencode-ai") printf 'opencode-ai@1.19.6\n'; exit 0 ;;
    "list -g --depth=0 @opencode/cli") exit 1 ;;
    "uninstall -g opencode-ai")
        rm -f "$C/npmprefix/bin/opencode"
        printf 'removed 1 package\n'
        exit 0 ;;
esac
exit 1
EOF
chmod +x "$C/bin/npm"
run_case mac-dual-shadow macos "$C/home/.opencode/bin:$C/npmprefix/bin:$C/brewprefix/bin" ""
check "mac-dual-shadow: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "mac-dual-shadow: removed shadowing curl binary" "[ ! -e '$C/home/.opencode/bin/opencode' ]"
check "mac-dual-shadow: uninstalled shadowing npm opencode-ai" "grep -Fx 'uninstall -g opencode-ai' '$C/npm.calls' >/dev/null 2>&1 && [ ! -e '$C/npmprefix/bin/opencode' ]"
check "mac-dual-shadow: OK 2.7.0 (not shadowed)" "has_row 'OK|opencode|2.7.0'"

# ==============================================================================
# 25. Linux V2 upgrade failure on safe >= 2.2.6 binary -> kept (NOT already up to date)
# ==============================================================================
C="$TMP_ROOT/linux-upgrade-fail-kept"
mkdir -p "$C/bin" "$C/home/.opencode/bin" "$C/home/.local/bin"
make_opencode_stub "$C/home/.opencode/bin/opencode" "opencode v2.6.6" "match" "connected" "fail"
ln -sf "$C/home/.opencode/bin/opencode" "$C/home/.local/bin/opencode"
run_case linux-upgrade-fail-kept linux "$C/home/.local/bin" ""
check "linux-upgrade-fail-kept: exit 0 (existing safe binary kept)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-upgrade-fail-kept: emitted upgrade failure WARN" "has_row_prefix 'WARN|opencode|opencode upgrade failed'"
check "linux-upgrade-fail-kept: OK 2.6.6 emitted" "has_row 'OK|opencode|2.6.6'"
check "linux-upgrade-fail-kept: logs Keeping existing OpenCode CLI (not already up to date)" \
    "grep -F 'Keeping existing OpenCode CLI (2.6.6) after upgrade failure' '$C/out' >/dev/null 2>&1 && ! grep -F 'already up to date' '$C/out' >/dev/null 2>&1"

# ==============================================================================
# 26. Linux guarded mkdir/ln failure -> ERROR row + exit footer (no silent set -e abort)
# ==============================================================================
C="$TMP_ROOT/linux-symlink-fail"
mkdir -p "$C/bin" "$C/home/.local"
printf 'blocking regular file\n' > "$C/home/.local/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
run_case linux-symlink-fail linux "$C/home/.local/bin" ""
check "linux-symlink-fail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-symlink-fail: recorded ERROR row for ~/.local/bin failure" "has_row_prefix 'ERROR|opencode|failed to create ~/.local/bin|'"
check "linux-symlink-fail: printed FAILED exit footer (not abrupt set -e abort)" "grep -F 'FAILED with' '$C/out' >/dev/null 2>&1"

# ==============================================================================
# 27. Archived Go 0.0.55 CLI on POSIX (Linux migrates to V2; macOS rejects < 2.2.6)
# ==============================================================================
C="$TMP_ROOT/linux-archived-go"
mkdir -p "$C/bin" "$C/home/.opencode/bin" "$C/home/.local/bin"
make_curl_stub "$C/bin" "2.7.0" "match" "connected"
make_opencode_stub "$C/home/.opencode/bin/opencode" "0.0.55" "stopped" "connected" "fail"
ln -sf "$C/home/.opencode/bin/opencode" "$C/home/.local/bin/opencode"
run_case linux-archived-go linux "$C/home/.local/bin" ""
check "linux-archived-go: exit 0 (0.0.55 migrated via V2 curl installer)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "linux-archived-go: invoked V2 curl installer with --no-modify-path" "grep -F 'opencode.ai/v2/install' '$C/curl.calls' >/dev/null 2>&1 && grep -Fx -- '--no-modify-path' '$C/installer.args' >/dev/null 2>&1"
check "linux-archived-go: OK 2.7.0" "has_row 'OK|opencode|2.7.0'"

C="$TMP_ROOT/mac-archived-go-minver"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf '0.0.55\n' > "$C/brewstate/install_ver_out"
printf '0.0.55\n' > "$C/brewstate/install_vnum"
run_case mac-archived-go-minver macos "$C/brewprefix/bin" ""
check "mac-archived-go-minver: exit 1 (0.0.55 < 2.2.6 rejected)" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "mac-archived-go-minver: ERROR mentions 0.0.55 and CVE-2026-154438" "has_row_prefix 'ERROR|opencode|' && grep -F '0.0.55' '$C/summary' >/dev/null 2>&1 && grep -F 'CVE-2026-154438' '$C/summary' >/dev/null 2>&1"

# ==============================================================================
# 28. Safe auth JSON parsing: {} and connections: [] treated as unauthenticated
# ==============================================================================
C="$TMP_ROOT/mac-auth-empty-obj"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf 'empty_obj\n' > "$C/brewstate/auth_mode"
run_case mac-auth-empty-obj macos "$C/brewprefix/bin" ""
check "mac-auth-empty-obj: exit 0 with WARN+ACTION for {}" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && has_row_prefix 'WARN|opencode|not authenticated -- run: opencode auth login' && has_row_prefix 'ACTION||opencode auth login'"

C="$TMP_ROOT/mac-auth-empty-conns"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate"
make_brew_stub "$C/bin"
printf 'empty_conns\n' > "$C/brewstate/auth_mode"
run_case mac-auth-empty-conns macos "$C/brewprefix/bin" ""
check "mac-auth-empty-conns: exit 0 with WARN+ACTION for connections:[]" \
    "[ \"\$(cat '$C/rc')\" = 0 ] && has_row_prefix 'WARN|opencode|not authenticated -- run: opencode auth login' && has_row_prefix 'ACTION||opencode auth login'"

# ==============================================================================
# 29. Linux curl empty downloaded script & npm list pkg@ verification
# ==============================================================================
C="$TMP_ROOT/linux-curl-empty"
mkdir -p "$C/bin" "$C/home/.local/bin"
cat > "$C/bin/curl" <<'EOF'
#!/usr/bin/env bash
out_file=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ] && [ $# -ge 2 ]; then out_file="$2"; shift 2; else shift; fi
done
if [ -n "$out_file" ]; then : > "$out_file"; fi
exit 0
EOF
chmod +x "$C/bin/curl"
run_case linux-curl-empty linux "$C/home/.local/bin" ""
check "linux-curl-empty: exit 1 on 0-byte installer script" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "linux-curl-empty: ERROR reports empty installer download" "has_row_prefix 'ERROR|opencode|OpenCode CLI download failed|' && grep -F 'empty' '$C/summary' >/dev/null 2>&1"

C="$TMP_ROOT/mac-npm-empty-list"
mkdir -p "$C/bin" "$C/brewprefix/bin" "$C/brewstate" "$C/npmprefix/bin"
make_brew_stub "$C/bin"
make_opencode_stub "$C/npmprefix/bin/opencode" "opencode v2.6.6" "stopped" "connected" "fail"
cat > "$C/bin/npm" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_NPM_LOG:-/dev/null}"
case "\$*" in
    "prefix -g") printf '%s\n' "$C/npmprefix"; exit 0 ;;
    "list -g --depth=0 opencode-ai") printf '%s\n+-- (empty)\n' "$C/npmprefix"; exit 0 ;;
    "list -g --depth=0 @opencode/cli") printf '%s\n+-- (empty)\n' "$C/npmprefix"; exit 0 ;;
esac
exit 1
EOF
chmod +x "$C/bin/npm"
run_case mac-npm-empty-list macos "$C/npmprefix/bin:$C/brewprefix/bin" ""
check "mac-npm-empty-list: does NOT misclassify empty npm list (exit 0 without pkg@) as npm shadow" \
    "! grep -F 'uninstall -g' '$C/npm.calls' >/dev/null 2>&1 && grep -F 'unknown source' '$C/summary' >/dev/null 2>&1"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$HOST_PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
