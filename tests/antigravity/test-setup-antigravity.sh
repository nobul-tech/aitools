#!/usr/bin/env bash
# test-setup-antigravity.sh -- isolated-HOME tests for scripts/setup-antigravity.sh
# and Step 16 ordering in scripts/aitools-install.sh/.ps1.
#
# Cases (each runs under its own temp HOME, log dir, summary file, stubbed PATH,
# and AITOOLS_AGY_APP_DIR -- never touches real HOME or /Applications):
#   dryrun     --dry-run and AITOOLS_DRY_RUN=1: exit 0, dry-run summary rows,
#              no curl or brew invoked
#   existing   existing agy (authenticated), pre-existing .app bundles on macOS
#              (direct-DMG coexistence: brew must NOT be called), agy update ran
#   warnings   existing agy: agy update fails + unauthenticated + legacy 1.x
#              dangling symlink -> exit 0 with WARN + ACTION + OK row
#   fresh      missing agy (mocked curl -o -> installs ~/.local/bin/agy on PATH) +
#              missing .app bundles on macOS -> brew install --cask creates both
#   curlfail   curl download fails (exit 22 + stderr) -> exit 1, ERROR includes
#              curl stderr reason, installer script never executed
#   nopath     fresh install writes ~/.local/bin/agy when ~/.local/bin not on PATH
#              -> exit 1, ERROR + ACTION
#   nobrew     (macOS only) missing brew + missing .app bundles -> exit 0, WARN + ACTION
#   linux-*    (Linux only) claude-code-web -> n/a (claude-code-web), headless local ->
#              n/a (headless), desktop local (DISPLAY=:0) -> WARN + ACTION (evaluating)
#   wiring     Step 16: Antigravity sits between Step 15 (Claude Code) and Step 17
#              (Vercel CLI) in both aitools-install.sh and aitools-install.ps1
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/antigravity/test-setup-antigravity.ps1). bash 3.2 compatible.
# Usage: bash tests/antigravity/test-setup-antigravity.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/antigravity/test-setup-antigravity.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/antigravity/test-setup-antigravity.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 29' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-antigravity.sh"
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
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 20
            fi
        fi
    fi
}

make_plist() { # app_dir, bundle_name, version
    local dir="$1/$2/Contents"
    mkdir -p "$dir"
    cat > "$dir/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleShortVersionString</key>
    <string>$3</string>
</dict>
</plist>
EOF
}

make_agy_stub() { # dest_path, version, update_rc, auth_rc
    cat > "$1" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_AGY_LOG:-/dev/null}"
case "\${1:-}" in
    --version) printf '%s\n' "$2"; exit 0 ;;
    update)
        if [ "$3" -eq 0 ]; then printf 'Already up to date\n'; else printf 'network unreachable\n' >&2; fi
        exit "$3" ;;
    login)
        if [ "\${2:-}" = "--status" ]; then
            if [ "$4" -eq 0 ]; then printf 'Signed in as test@example.invalid (Google OAuth).\n'; else printf 'Not signed in.\n' >&2; fi
            exit "$4"
        fi ;;
esac
exit 0
EOF
    chmod +x "$1"
}

has_row() { # exact summary line
    grep -Fx -- "$1" "$C/summary" >/dev/null 2>&1
}

has_row_prefix() { # prefix match in summary
    grep -F -- "$1" "$C/summary" >/dev/null 2>&1
}

# run_case <name> <extra_path> <display_val> <env_val> [script_args...]
# Minimal PATH excludes real ~/.local/bin and /opt/homebrew/bin so host tools never leak in.
run_case() {
    local name="$1" extra_path="$2" disp="$3" env_mode="$4"
    shift 4
    C="$TMP_ROOT/$name"
    mkdir -p "$C/home" "$C/logs" "$C/apps" "$C/bin"
    : > "$C/summary"
    local base_path="/usr/bin:/bin"
    local run_path="$C/bin:$base_path"
    if [ -n "$extra_path" ]; then
        run_path="$extra_path:$run_path"
    fi
    local env_args=()
    env_args+=(HOME="$C/home")
    env_args+=(PATH="$run_path")
    env_args+=(AITOOLS_LOG_DIR="$C/logs")
    env_args+=(AITOOLS_SUMMARY_FILE="$C/summary")
    env_args+=(AITOOLS_AGY_APP_DIR="$C/apps")
    env_args+=(AITOOLS_AGY_LEGACY_BIN_DIR="$C/home/.antigravity/antigravity/bin")
    env_args+=(STUB_AGY_LOG="$C/agy.calls")
    env_args+=(STUB_BREW_LOG="$C/brew.calls")
    env_args+=(STUB_CURL_LOG="$C/curl.calls")
    if [ -n "$disp" ]; then
        env_args+=(DISPLAY="$disp")
    fi
    if [ -n "$env_mode" ]; then
        env_args+=(AITOOLS_ENVIRONMENT="$env_mode")
    fi
    if [ -n "${EXTRA_DRY_ENV:-}" ]; then
        env_args+=(AITOOLS_DRY_RUN="$EXTRA_DRY_ENV")
    fi
    env -i "${env_args[@]}" "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

# --- 1. Dry run (--dry-run and AITOOLS_DRY_RUN=1) ----------------------------
EXTRA_DRY_ENV=""
C="$TMP_ROOT/dryrun-flag"
mkdir -p "$C/bin"
printf '#!/usr/bin/env bash\necho "SHOULD NOT RUN" >&2; exit 99\n' > "$C/bin/curl"
printf '#!/usr/bin/env bash\necho "SHOULD NOT RUN" >&2; exit 99\n' > "$C/bin/brew"
chmod +x "$C/bin/curl" "$C/bin/brew"
run_case dryrun-flag "" "" "local" --dry-run
check "dryrun --dry-run: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dryrun --dry-run: CLI dry-run row" "has_row 'OK|antigravity cli|dry-run: would install'"
if [ "$PLATFORM" = macos ]; then
    check "dryrun --dry-run (macOS): App dry-run row" "has_row 'OK|antigravity|dry-run: would install'"
    check "dryrun --dry-run (macOS): IDE dry-run row" "has_row 'OK|antigravity ide|dry-run: would install'"
else
    check "dryrun --dry-run (Linux headless): App n/a (headless)" "has_row 'OK|antigravity|n/a (headless)'"
    check "dryrun --dry-run (Linux headless): IDE n/a (headless)" "has_row 'OK|antigravity ide|n/a (headless)'"
fi

EXTRA_DRY_ENV="1"
run_case dryrun-env "" "" "local"
EXTRA_DRY_ENV=""
check "dryrun AITOOLS_DRY_RUN=1: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "dryrun AITOOLS_DRY_RUN=1: CLI dry-run row" "has_row 'OK|antigravity cli|dry-run: would install'"

# --- 2. Existing agy (auth OK) + pre-existing .app bundles on macOS ----------
C="$TMP_ROOT/existing"
mkdir -p "$C/bin" "$C/apps"
make_agy_stub "$C/bin/agy" "1.5.28" 0 0
if [ "$PLATFORM" = macos ]; then
    make_plist "$C/apps" "Antigravity.app" "2.39.0"
    make_plist "$C/apps" "Antigravity IDE.app" "2.10.0"
    # Fail loudly if brew is ever invoked for pre-existing direct-DMG .app bundles!
    printf '#!/usr/bin/env bash\necho "brew should not run" >&2; exit 99\n' > "$C/bin/brew"
    chmod +x "$C/bin/brew"
fi
run_case existing "" "" "local"
check "existing: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "existing: CLI OK 1.5.28" "has_row 'OK|antigravity cli|1.5.28'"
check "existing: agy update invoked" "grep -Fx 'update' '$C/agy.calls' >/dev/null 2>&1"
check "existing: agy login --status invoked" "grep -Fx 'login --status' '$C/agy.calls' >/dev/null 2>&1"
check "existing: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"
if [ "$PLATFORM" = macos ]; then
    check "existing (macOS): App OK 2.39.0 from Info.plist" "has_row 'OK|antigravity|2.39.0'"
    check "existing (macOS): IDE OK 2.10.0 from Info.plist" "has_row 'OK|antigravity ide|2.10.0'"
fi

# --- 3. Existing agy: update fail + unauthenticated + legacy dangling symlink -
C="$TMP_ROOT/warnings"
mkdir -p "$C/bin" "$C/apps" "$C/home/.antigravity/antigravity/bin"
make_agy_stub "$C/bin/agy" "1.5.28" 1 1
ln -s "/nonexistent/legacy/antigravity" "$C/home/.antigravity/antigravity/bin/agy"
if [ "$PLATFORM" = macos ]; then
    make_plist "$C/apps" "Antigravity.app" "2.39.0"
    make_plist "$C/apps" "Antigravity IDE.app" "2.10.0"
fi
run_case warnings "" "" "local"
check "warnings: exit 0 (installed tool works)" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "warnings: CLI still emits OK 1.5.28" "has_row 'OK|antigravity cli|1.5.28'"
check "warnings: dangling legacy 1.x symlink warned" "has_row_prefix 'WARN|antigravity cli|dangling legacy 1.x symlink'"
check "warnings: agy update failure warned" "has_row_prefix 'WARN|antigravity cli|agy update failed'"
check "warnings: unauthenticated warned with remediation" "has_row_prefix 'WARN|antigravity cli|not authenticated -- run: agy login'"
check "warnings: login ACTION emitted" "has_row_prefix 'ACTION||Run: agy login'"

# --- 4. Fresh install via stub curl -o (+ stub brew on macOS) ----------------
C="$TMP_ROOT/fresh"
mkdir -p "$C/bin" "$C/home/.local/bin" "$C/apps"
cat > "$C/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_CURL_LOG:-/dev/null}"
out_file=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ] && [ $# -ge 2 ]; then
        out_file="$2"
        shift 2
    else
        shift
    fi
done
write_script() {
    cat <<'INST'
#!/usr/bin/env bash
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/agy" <<'AGY'
#!/usr/bin/env bash
case "${1:-}" in
    --version) printf '1.5.28\n'; exit 0 ;;
    login) printf 'Signed in as fresh@example.invalid (Google OAuth).\n'; exit 0 ;;
esac
exit 0
AGY
chmod +x "$HOME/.local/bin/agy"
printf 'Installed agy 1.5.28\n'
INST
}
if [ -n "$out_file" ]; then
    write_script > "$out_file"
else
    write_script
fi
EOF
chmod +x "$C/bin/curl"
if [ "$PLATFORM" = macos ]; then
    cat > "$C/bin/brew" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_BREW_LOG:-/dev/null}"
case "$*" in
    "install --cask antigravity")
        mkdir -p "$AITOOLS_AGY_APP_DIR/Antigravity.app/Contents"
        cat > "$AITOOLS_AGY_APP_DIR/Antigravity.app/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>2.39.0</string></dict></plist>
PL
        printf '==> Installing Cask antigravity\n'; exit 0 ;;
    "install --cask antigravity-ide")
        mkdir -p "$AITOOLS_AGY_APP_DIR/Antigravity IDE.app/Contents"
        cat > "$AITOOLS_AGY_APP_DIR/Antigravity IDE.app/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>2.10.0</string></dict></plist>
PL
        printf '==> Installing Cask antigravity-ide\n'; exit 0 ;;
esac
exit 1
EOF
    chmod +x "$C/bin/brew"
fi
run_case fresh "$C/home/.local/bin" "" "local"
check "fresh: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "fresh: curl called with official install.sh URL" "grep -F 'https://antigravity.google/cli/install.sh' '$C/curl.calls' >/dev/null 2>&1"
check "fresh: CLI OK 1.5.28" "has_row 'OK|antigravity cli|1.5.28'"
if [ "$PLATFORM" = macos ]; then
    check "fresh (macOS): brew installed antigravity cask" "grep -Fx 'install --cask antigravity' '$C/brew.calls' >/dev/null 2>&1"
    check "fresh (macOS): brew installed antigravity-ide cask" "grep -Fx 'install --cask antigravity-ide' '$C/brew.calls' >/dev/null 2>&1"
    check "fresh (macOS): App OK 2.39.0" "has_row 'OK|antigravity|2.39.0'"
    check "fresh (macOS): IDE OK 2.10.0" "has_row 'OK|antigravity ide|2.10.0'"
fi

# --- 4b. curl download failure captures stderr and never executes partial ----
C="$TMP_ROOT/curlfail"
mkdir -p "$C/bin" "$C/apps"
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
if [ "$PLATFORM" = macos ]; then
    make_plist "$C/apps" "Antigravity.app" "2.39.0"
    make_plist "$C/apps" "Antigravity IDE.app" "2.10.0"
fi
run_case curlfail "" "" "local"
check "curlfail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "curlfail: ERROR includes curl stderr reason" "has_row_prefix 'ERROR|antigravity cli|Antigravity CLI download failed (exit 22)|' && grep -F '404' '$C/summary' >/dev/null 2>&1"
check "curlfail: partial script not executed" "[ ! -e '$C/home/SHOULD_NOT_RUN' ]"

# --- 5. Fresh install into ~/.local/bin when ~/.local/bin is NOT on PATH -----
C="$TMP_ROOT/nopath"
mkdir -p "$C/bin" "$C/apps"
cp "$TMP_ROOT/fresh/bin/curl" "$C/bin/curl"
if [ "$PLATFORM" = macos ]; then
    make_plist "$C/apps" "Antigravity.app" "2.39.0"
    make_plist "$C/apps" "Antigravity IDE.app" "2.10.0"
fi
run_case nopath "" "" "local"
check "nopath: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
check "nopath: ERROR installed but not on PATH" "has_row_prefix 'ERROR|antigravity cli|installed but not on PATH|'"
check "nopath: ACTION add ~/.local/bin to PATH" "has_row_prefix 'ACTION||Add ~/.local/bin to PATH'"

# --- 6. macOS missing brew + missing .app bundles ----------------------------
if [ "$PLATFORM" = macos ]; then
    C="$TMP_ROOT/nobrew"
    mkdir -p "$C/bin" "$C/apps"
    make_agy_stub "$C/bin/agy" "1.5.28" 0 0
    run_case nobrew "" "" "local"
    check "nobrew (macOS): exit 0 (warnings only)" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "nobrew (macOS): App WARN Homebrew not found" "has_row_prefix 'WARN|antigravity|Homebrew not found'"
    check "nobrew (macOS): IDE WARN Homebrew not found" "has_row_prefix 'WARN|antigravity ide|Homebrew not found'"
fi

# --- 7. Linux environment branches (claude-code-web, headless, desktop) ------
if [ "$PLATFORM" = linux ]; then
    C="$TMP_ROOT/linux-ccweb"
    mkdir -p "$C/bin"
    make_agy_stub "$C/bin/agy" "1.5.28" 0 1
    run_case linux-ccweb "" "" "claude-code-web"
    check "linux claude-code-web: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "linux claude-code-web: CLI OK 1.5.28" "has_row 'OK|antigravity cli|1.5.28'"
    check "linux claude-code-web: headless auth WARN+ACTION mention --no-browser" "has_row_prefix 'WARN|antigravity cli|not authenticated -- run: agy login --no-browser' && has_row_prefix 'ACTION||Run: agy login --no-browser'"
    check "linux claude-code-web: App n/a (claude-code-web)" "has_row 'OK|antigravity|n/a (claude-code-web)'"
    check "linux claude-code-web: IDE n/a (claude-code-web)" "has_row 'OK|antigravity ide|n/a (claude-code-web)'"

    C="$TMP_ROOT/linux-headless"
    mkdir -p "$C/bin"
    make_agy_stub "$C/bin/agy" "1.5.28" 0 0
    run_case linux-headless "" "" "local"
    check "linux local headless: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "linux local headless: App n/a (headless)" "has_row 'OK|antigravity|n/a (headless)'"
    check "linux local headless: IDE n/a (headless)" "has_row 'OK|antigravity ide|n/a (headless)'"

    C="$TMP_ROOT/linux-desktop"
    mkdir -p "$C/bin"
    make_agy_stub "$C/bin/agy" "1.5.28" 0 0
    run_case linux-desktop "" ":0" "local"
    check "linux local desktop: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "linux local desktop: App WARN manual (evaluating)" "has_row_prefix 'WARN|antigravity|Linux Desktop install is manual'"
    check "linux local desktop: IDE WARN manual (evaluating)" "has_row_prefix 'WARN|antigravity ide|Linux Desktop install is manual'"
    check "linux local desktop: ACTION points to antigravity.google/download/?os=linux" "has_row_prefix 'https://antigravity.google/download/?os=linux'"
fi

# --- 8. Installer Step 16 ordering adjacent to Step 15 (Claude Code) ---------
C=""
check "wiring: aitools-install.sh has Step 16 between Step 15 and Step 17" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$s15 = index(\$t, \"Step 15: Claude Code CLI\");
    my \$s16 = index(\$t, \"Step 16: Antigravity\");
    my \$s17 = index(\$t, \"Step 17: Vercel CLI\");
    exit((\$s15 > 0 && \$s15 < \$s16 && \$s16 < \$s17) ? 0 : 1);
' '$ROOT/scripts/aitools-install.sh'"

check "wiring: aitools-install.ps1 has Step 16 between Step 15 and Step 17" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$s15 = index(\$t, \"Step 15: Claude Code CLI\");
    my \$s16 = index(\$t, \"Step 16: Antigravity\");
    my \$s17 = index(\$t, \"Step 17: Vercel CLI\");
    exit((\$s15 > 0 && \$s15 < \$s16 && \$s16 < \$s17) ? 0 : 1);
' '$ROOT/scripts/aitools-install.ps1'"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
