#!/usr/bin/env bash
# test-setup-brew.sh -- isolated-HOME tests for scripts/setup-brew.sh
# and Step 0b Homebrew wiring in scripts/aitools-install.sh/.ps1 and build-deploy.sh.
#
# Cases (each runs under its own temp HOME, log dir, summary file, stubbed PATH,
# and AITOOLS_BREW_KNOWN_PATHS -- never touches real HOME or host Homebrew):
#   macOS:
#     existing-uptodate  brew on PATH -> runs `brew update` (NOT `brew upgrade`),
#                        exits 0, emits OK|brew|7.0.21, no WARN/ERROR
#     existing-updfail   brew on PATH, `brew update` fails -> exits 0, WARN + OK|brew|7.0.21
#     offpath-known      brew absent on PATH, present at AITOOLS_BREW_KNOWN_PATHS ->
#                        loads `brew shellenv`, runs `brew update`, no curl, OK|brew|7.0.21
#     shellenv-stderr    `brew shellenv` emits a stderr warning + valid stdout export ->
#                        exits 0, eval ignores stderr, runs `brew update`, OK|brew|7.0.21
#     shellenv-badeval   `brew shellenv` prints broken shell syntax on stdout ->
#                        eval failure caught cleanly, falls back to PATH prepend, OK|brew|7.0.21
#     version-stderr     `brew --version` prints stderr warning before `Homebrew 7.0.21` ->
#                        emits OK|brew|7.0.21 (never corrupted by warning line)
#     fresh-install      brew missing -> downloads official install.sh via curl, runs
#                        with NONINTERACTIVE=1 (non-interactive stdin), verifies brew -> OK
#     fresh-curl-fail    curl exits 22 -> exits 1, ERROR includes curl stderr, partial
#                        script never executed
#     fresh-inst-fail    installer script exits 1 -> exits 1, ERROR recorded
#     fresh-nopath       installer exits 0 without placing brew on PATH/known paths ->
#                        exits 1, ERROR installed but not on PATH + ACTION
#     dryrun-existing    brew on PATH + --dry-run -> exits 0, brew update NOT run,
#                        OK|brew|dry-run: would update
#     dryrun-missing     brew missing + --dry-run / AITOOLS_DRY_RUN=1 -> exits 0,
#                        curl NOT run, OK|brew|dry-run: would install
#   Linux:
#     linux-plain        exits 0, OK|brew|n/a (linux), no curl/brew invoked
#     linux-dryrun       --dry-run and AITOOLS_DRY_RUN=1 -> exits 0, OK|brew|n/a (linux)
#   Cross-platform wiring:
#     wiring-install     Step 0b: Homebrew precedes Step 1: gh CLI in aitools-install.sh/.ps1,
#                        setup-brew registered in install_tool / Get-InstallTool,
#                        brew shellenv refreshed after Step 0b in aitools-install.sh
#     wiring-build       build-deploy.sh copies deploy/setup-brew.sh and deploy/setup-brew.ps1
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/brew/test-setup-brew.ps1). bash 3.2 compatible.
# Usage: bash tests/brew/test-setup-brew.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/brew/test-setup-brew.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/brew/test-setup-brew.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 41' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-brew.sh"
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

make_brew_stub() { # dest_path, version, update_rc, bin_dir_for_shellenv
    local dest="$1" ver="$2" upd_rc="$3" bindir="$4"
    cat > "$dest" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BREW_LOG:-/dev/null}"
case "\${1:-}" in
    --version)
        printf 'Homebrew %s\n' "$ver"
        exit 0 ;;
    shellenv)
        printf 'export PATH="%s:\$PATH"\n' "$bindir"
        exit 0 ;;
    update)
        if [ "$upd_rc" -eq 0 ]; then
            printf 'Already up-to-date.\n'
        else
            printf 'fatal: unable to access repository\n' >&2
        fi
        exit "$upd_rc" ;;
    upgrade)
        printf 'ERROR: brew upgrade must NOT be called\n' >&2
        exit 99 ;;
esac
exit 0
EOF
    chmod +x "$dest"
}

has_row() { # exact summary line
    grep -Fx -- "$1" "$C/summary" >/dev/null 2>&1
}

has_row_prefix() { # prefix match in summary
    grep -F -- "$1" "$C/summary" >/dev/null 2>&1
}

# run_case <name> <known_paths_val> [script_args...]
# Minimal PATH (/usr/bin:/bin plus case bin) excludes real /opt/homebrew/bin and /usr/local/bin.
run_case() {
    local name="$1" known_paths="$2"
    shift 2
    C="$TMP_ROOT/$name"
    mkdir -p "$C/home" "$C/logs" "$C/bin"
    : > "$C/summary"
    local run_path="$C/bin:/usr/bin:/bin"
    local env_args=()
    env_args+=(HOME="$C/home")
    env_args+=(PATH="$run_path")
    env_args+=(AITOOLS_LOG_DIR="$C/logs")
    env_args+=(AITOOLS_SUMMARY_FILE="$C/summary")
    env_args+=(AITOOLS_BREW_KNOWN_PATHS="$known_paths")
    env_args+=(STUB_BREW_LOG="$C/brew.calls")
    env_args+=(STUB_CURL_LOG="$C/curl.calls")
    env_args+=(STUB_INST_LOG="$C/inst.env")
    if [ -n "${EXTRA_DRY_ENV:-}" ]; then
        env_args+=(AITOOLS_DRY_RUN="$EXTRA_DRY_ENV")
    fi
    if [ -n "${EXTRA_FORCE_ENV:-}" ]; then
        env_args+=(AITOOLS_FORCE="$EXTRA_FORCE_ENV")
    fi
    env -i "${env_args[@]}" "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    echo $? > "$C/rc"
}

EXTRA_DRY_ENV=""
EXTRA_FORCE_ENV=""

# --- 0. Script presence & syntax ---------------------------------------------
check "setup-brew.sh exists and passes syntax check" "[ -f '$SCRIPT' ] && '$TB' -n '$SCRIPT'"

if [ "$PLATFORM" = macos ]; then
    # --- 1. Existing brew on PATH: brew update succeeds ----------------------
    C="$TMP_ROOT/existing-uptodate"
    mkdir -p "$C/bin"
    make_brew_stub "$C/bin/brew" "7.0.21" 0 "$C/bin"
    run_case existing-uptodate ""
    check "existing-uptodate: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "existing-uptodate: brew update invoked" "grep -Fx 'update' '$C/brew.calls' >/dev/null 2>&1"
    check "existing-uptodate: brew upgrade NOT invoked" "! grep -E '^upgrade' '$C/brew.calls' >/dev/null 2>&1"
    check "existing-uptodate: OK|brew|7.0.21 emitted" "has_row 'OK|brew|7.0.21'"
    check "existing-uptodate: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

    # --- 2. Existing brew on PATH: brew update fails -> WARN + still OK ------
    C="$TMP_ROOT/existing-updfail"
    mkdir -p "$C/bin"
    make_brew_stub "$C/bin/brew" "7.0.21" 1 "$C/bin"
    run_case existing-updfail ""
    check "existing-updfail: exit 0 (existing brew works)" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "existing-updfail: WARN brew update failed" "has_row_prefix 'WARN|brew|brew update failed'"
    check "existing-updfail: still emits OK|brew|7.0.21" "has_row 'OK|brew|7.0.21'"
    check "existing-updfail: no ERROR rows" "! grep -E '^ERROR\|' '$C/summary' >/dev/null 2>&1"

    # --- 3. Brew off-PATH at known prefix -> loads shellenv + brew update ----
    C="$TMP_ROOT/offpath-known"
    mkdir -p "$C/bin" "$C/opt-homebrew/bin"
    make_brew_stub "$C/opt-homebrew/bin/brew" "7.0.21" 0 "$C/opt-homebrew/bin"
    printf '#!/usr/bin/env bash\necho "curl should not run" >&2; exit 99\n' > "$C/bin/curl"
    chmod +x "$C/bin/curl"
    run_case offpath-known "$C/opt-homebrew/bin/brew"
    check "offpath-known: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "offpath-known: shellenv invoked" "grep -Fx 'shellenv' '$C/brew.calls' >/dev/null 2>&1"
    check "offpath-known: brew update invoked" "grep -Fx 'update' '$C/brew.calls' >/dev/null 2>&1"
    check "offpath-known: curl NOT invoked" "[ ! -f '$C/curl.calls' ]"
    check "offpath-known: OK|brew|7.0.21 emitted" "has_row 'OK|brew|7.0.21'"

    # --- 3b. brew shellenv emits stderr warning + valid stdout export --------
    C="$TMP_ROOT/shellenv-stderr"
    mkdir -p "$C/bin" "$C/opt-homebrew/bin"
    cat > "$C/opt-homebrew/bin/brew" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BREW_LOG:-/dev/null}"
case "\${1:-}" in
    --version) printf 'Homebrew 7.0.21\n'; exit 0 ;;
    shellenv)
        printf 'Warning: /opt/homebrew/bin is not in your PATH (non-bash syntax!)\n' >&2
        printf 'export PATH="%s:\$PATH"\nexport STUB_SHELLENV_OK=yes\n' "$C/opt-homebrew/bin"
        exit 0 ;;
    update)
        printf 'SHELLENV=%s\n' "\${STUB_SHELLENV_OK:-no}" > "\${STUB_INST_LOG:-/dev/null}"
        printf 'Already up-to-date.\n'
        exit 0 ;;
esac
exit 0
EOF
    chmod +x "$C/opt-homebrew/bin/brew"
    run_case shellenv-stderr "$C/opt-homebrew/bin/brew"
    check "shellenv-stderr: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "shellenv-stderr: stdout export applied (stderr not eval'd)" "grep -Fx 'SHELLENV=yes' '$C/inst.env' >/dev/null 2>&1"
    check "shellenv-stderr: no bash syntax error in output" "! grep -E 'syntax error|command not found' '$C/out' >/dev/null 2>&1"
    check "shellenv-stderr: OK|brew|7.0.21 emitted" "has_row 'OK|brew|7.0.21'"

    # --- 3c. brew shellenv returns failing command -> fallback PATH prepend --
    C="$TMP_ROOT/shellenv-badeval"
    mkdir -p "$C/bin" "$C/opt-homebrew/bin"
    cat > "$C/opt-homebrew/bin/brew" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_BREW_LOG:-/dev/null}"
case "${1:-}" in
    --version) printf 'Homebrew 7.0.21\n'; exit 0 ;;
    shellenv)  printf 'false\n'; exit 0 ;;
    update)
        printf 'PATH=%s\n' "$PATH" > "${STUB_INST_LOG:-/dev/null}"
        printf 'Already up-to-date.\n'
        exit 0 ;;
esac
exit 0
EOF
    chmod +x "$C/opt-homebrew/bin/brew"
    run_case shellenv-badeval "$C/opt-homebrew/bin/brew"
    check "shellenv-badeval: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "shellenv-badeval: fallback prepended brew dir to PATH" "grep -F '$C/opt-homebrew/bin' '$C/inst.env' >/dev/null 2>&1"
    check "shellenv-badeval: OK|brew|7.0.21 emitted" "has_row 'OK|brew|7.0.21'"

    # --- 3d. brew --version emits stderr warning before Homebrew 7.0.21 ------
    C="$TMP_ROOT/version-stderr"
    mkdir -p "$C/bin"
    cat > "$C/bin/brew" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_BREW_LOG:-/dev/null}"
case "${1:-}" in
    --version)
        printf 'Warning: some deprecation notice\n' >&2
        printf 'Homebrew 7.0.21\n'
        exit 0 ;;
    update) printf 'Already up-to-date.\n'; exit 0 ;;
esac
exit 0
EOF
    chmod +x "$C/bin/brew"
    run_case version-stderr ""
    check "version-stderr: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "version-stderr: OK|brew|7.0.21 (stderr warning ignored)" "has_row 'OK|brew|7.0.21'"
    check "version-stderr: no Warning in summary" "! grep -F 'Warning:' '$C/summary' >/dev/null 2>&1"

    # --- 4. Missing brew -> official install.sh with NONINTERACTIVE=1 --------
    C="$TMP_ROOT/fresh-install"
    mkdir -p "$C/bin" "$C/opt-homebrew/bin"
    TARGET_BREW="$C/opt-homebrew/bin/brew"
    TARGET_BINDIR="$C/opt-homebrew/bin"
    cat > "$C/bin/curl" <<EOF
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
cat > "\$out_file" <<'INST'
#!/usr/bin/env bash
printf 'NONINTERACTIVE=%s\n' "\${NONINTERACTIVE:-}" > "\${STUB_INST_LOG:-/dev/null}"
cat > "$TARGET_BREW" <<'BRW'
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${STUB_BREW_LOG:-/dev/null}"
case "\${1:-}" in
    --version) printf 'Homebrew 7.0.21\n'; exit 0 ;;
    shellenv)  printf 'export PATH="$TARGET_BINDIR:\$PATH"\n'; exit 0 ;;
esac
exit 0
BRW
chmod +x "$TARGET_BREW"
printf '==> Installation successful!\n'
INST
EOF
    chmod +x "$C/bin/curl"
    run_case fresh-install "$TARGET_BREW"
    check "fresh-install: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "fresh-install: curl called with official Homebrew install.sh URL" "grep -F 'https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh' '$C/curl.calls' >/dev/null 2>&1"
    check "fresh-install: NONINTERACTIVE=1 passed in non-interactive mode" "grep -Fx 'NONINTERACTIVE=1' '$C/inst.env' >/dev/null 2>&1"
    check "fresh-install: OK|brew|7.0.21 emitted" "has_row 'OK|brew|7.0.21'"
    check "fresh-install: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

    # --- 5. Missing brew: curl download fails -> exit 1 + ERROR --------------
    C="$TMP_ROOT/fresh-curl-fail"
    mkdir -p "$C/bin"
    cat > "$C/bin/curl" <<'EOF'
#!/usr/bin/env bash
out_file=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ] && [ $# -ge 2 ]; then out_file="$2"; shift 2; else shift; fi
done
if [ -n "$out_file" ]; then printf 'touch "$HOME/SHOULD_NOT_RUN"\n' > "$out_file"; fi
printf 'curl: (22) The requested URL returned error: 503\n' >&2
exit 22
EOF
    chmod +x "$C/bin/curl"
    run_case fresh-curl-fail ""
    check "fresh-curl-fail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
    check "fresh-curl-fail: ERROR includes curl stderr" "has_row_prefix 'ERROR|brew|Homebrew installer download failed (exit 22)|' && grep -F '503' '$C/summary' >/dev/null 2>&1"
    check "fresh-curl-fail: partial script NOT executed" "[ ! -e '$C/home/SHOULD_NOT_RUN' ]"

    # --- 6. Missing brew: installer exits 1 -> exit 1 + ERROR ----------------
    C="$TMP_ROOT/fresh-inst-fail"
    mkdir -p "$C/bin"
    cat > "$C/bin/curl" <<'EOF'
#!/usr/bin/env bash
out_file=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ] && [ $# -ge 2 ]; then out_file="$2"; shift 2; else shift; fi
done
cat > "$out_file" <<'INST'
#!/usr/bin/env bash
printf 'Error: Xcode CLT missing\n' >&2
exit 1
INST
EOF
    chmod +x "$C/bin/curl"
    run_case fresh-inst-fail ""
    check "fresh-inst-fail: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
    check "fresh-inst-fail: ERROR Homebrew install failed" "has_row_prefix 'ERROR|brew|Homebrew install failed (exit 1)|'"

    # --- 7. Missing brew: installer exits 0 but brew not found -> exit 1 -----
    C="$TMP_ROOT/fresh-nopath"
    mkdir -p "$C/bin"
    cat > "$C/bin/curl" <<'EOF'
#!/usr/bin/env bash
out_file=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ] && [ $# -ge 2 ]; then out_file="$2"; shift 2; else shift; fi
done
cat > "$out_file" <<'INST'
#!/usr/bin/env bash
printf 'Installed somewhere unknown\n'
exit 0
INST
EOF
    chmod +x "$C/bin/curl"
    run_case fresh-nopath ""
    check "fresh-nopath: exit 1" "[ \"\$(cat '$C/rc')\" = 1 ]"
    check "fresh-nopath: ERROR installed but not on PATH" "has_row_prefix 'ERROR|brew|installed but not on PATH|'"
    check "fresh-nopath: ACTION mentions /opt/homebrew/bin" "has_row_prefix 'ACTION||Add /opt/homebrew/bin'"

    # --- 8. Dry run: existing brew -> would update, brew update NOT run ------
    C="$TMP_ROOT/dryrun-existing"
    mkdir -p "$C/bin"
    make_brew_stub "$C/bin/brew" "7.0.21" 99 "$C/bin"
    run_case dryrun-existing "" --dry-run
    check "dryrun-existing: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "dryrun-existing: brew update NOT invoked" "! grep -Fx 'update' '$C/brew.calls' >/dev/null 2>&1"
    check "dryrun-existing: OK|brew|dry-run: would update" "has_row 'OK|brew|dry-run: would update'"

    # --- 9. Dry run: missing brew (--dry-run and AITOOLS_DRY_RUN=1) ----------
    C="$TMP_ROOT/dryrun-missing-flag"
    mkdir -p "$C/bin"
    printf '#!/usr/bin/env bash\necho "curl should not run" >&2; exit 99\n' > "$C/bin/curl"
    chmod +x "$C/bin/curl"
    run_case dryrun-missing-flag "" --dry-run
    check "dryrun-missing --dry-run: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "dryrun-missing --dry-run: OK|brew|dry-run: would install" "has_row 'OK|brew|dry-run: would install'"

    EXTRA_DRY_ENV="1"
    C="$TMP_ROOT/dryrun-missing-env"
    mkdir -p "$C/bin"
    printf '#!/usr/bin/env bash\necho "curl should not run" >&2; exit 99\n' > "$C/bin/curl"
    chmod +x "$C/bin/curl"
    run_case dryrun-missing-env ""
    EXTRA_DRY_ENV=""
    check "dryrun-missing AITOOLS_DRY_RUN=1: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "dryrun-missing AITOOLS_DRY_RUN=1: OK|brew|dry-run: would install" "has_row 'OK|brew|dry-run: would install'"
else
    # --- Linux: n/a (linux) on plain, --dry-run, and AITOOLS_DRY_RUN=1 -------
    C="$TMP_ROOT/linux-plain"
    mkdir -p "$C/bin"
    printf '#!/usr/bin/env bash\necho "SHOULD NOT RUN" >&2; exit 99\n' > "$C/bin/curl"
    printf '#!/usr/bin/env bash\necho "SHOULD NOT RUN" >&2; exit 99\n' > "$C/bin/brew"
    chmod +x "$C/bin/curl" "$C/bin/brew"
    run_case linux-plain ""
    check "linux-plain: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "linux-plain: OK|brew|n/a (linux)" "has_row 'OK|brew|n/a (linux)'"
    check "linux-plain: no WARN or ERROR rows" "! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null 2>&1"

    C="$TMP_ROOT/linux-dryrun"
    mkdir -p "$C/bin"
    run_case linux-dryrun "" --dry-run
    check "linux-dryrun --dry-run: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "linux-dryrun --dry-run: OK|brew|n/a (linux)" "has_row 'OK|brew|n/a (linux)'"

    EXTRA_DRY_ENV="1"
    run_case linux-dryrun-env ""
    EXTRA_DRY_ENV=""
    check "linux-dryrun AITOOLS_DRY_RUN=1: exit 0" "[ \"\$(cat '$C/rc')\" = 0 ]"
    check "linux-dryrun AITOOLS_DRY_RUN=1: OK|brew|n/a (linux)" "has_row 'OK|brew|n/a (linux)'"
fi

# --- Wiring checks (both macOS and Linux) ------------------------------------
C=""
check "wiring: aitools-install.sh has Step 0b: Homebrew before Step 1: gh CLI" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$s0 = index(\$t, \"0. System prerequisites\");
    my \$s0b = index(\$t, \"Step 0b: Homebrew\");
    my \$s1 = index(\$t, \"Step 1: gh CLI\");
    my \$tool = index(\$t, \"setup-brew)\");
    exit((\$s0 > 0 && \$s0 < \$s0b && \$s0b < \$s1 && \$tool > 0) ? 0 : 1);
' '$ROOT/scripts/aitools-install.sh'"

check "wiring: aitools-install.sh re-evaluates brew shellenv after Step 0b" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$s0b = index(\$t, \"Step 0b: Homebrew\");
    my \$s1 = index(\$t, \"Step 1: gh CLI\");
    exit 1 unless (\$s0b > 0 && \$s1 > \$s0b);
    my \$seg = substr(\$t, \$s0b, \$s1 - \$s0b);
    exit((\$seg =~ /brew shellenv/) ? 0 : 1);
' '$ROOT/scripts/aitools-install.sh'"

check "wiring: aitools-install.ps1 has Step 0b: Homebrew before Step 1: gh CLI" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    my \$s0 = index(\$t, \"0. System prerequisites\");
    my \$s0b = index(\$t, \"Step 0b: Homebrew\");
    my \$s1 = index(\$t, \"Step 1: gh CLI\");
    my \$tool = index(\$t, \"\\\"setup-brew\\\"\");
    exit((\$s0 > 0 && \$s0 < \$s0b && \$s0b < \$s1 && \$tool > 0) ? 0 : 1);
' '$ROOT/scripts/aitools-install.ps1'"

check "wiring: build-deploy.sh copies setup-brew.sh and setup-brew.ps1" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    exit((\$t =~ /deploy\/setup-brew\.sh/ && \$t =~ /deploy\/setup-brew\.ps1/) ? 0 : 1);
' '$ROOT/scripts/build-deploy.sh'"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
