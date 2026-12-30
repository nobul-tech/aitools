#!/usr/bin/env bash
# setup-codex.sh -- Installs/upgrades OpenAI Codex CLI on macOS and Linux.
# Safe to re-run -- upgrades on every run via `codex update` (no silent skip).
#
# Intent:
#   Purpose: Install and upgrade standalone OpenAI Codex CLI (`codex`) across
#     macOS and Linux (including claude-code-web and cursor-cloud), enforce
#     minVersion 0.39.0 (blocking <= 0.38.0 advisories), migrate non-preferred
#     CLI channels (Homebrew cask codex, global npm, global bun) install-first
#     without touching desktop apps or app-server-daemon, and check auth state.
#   Scope: POSIX standalone Codex CLI installation, rerun upgrade, channel
#     migration, version floor enforcement, PATH verification, and read-only
#     `codex login status` check. Windows lives in scripts/setup-codex.ps1.
#   Audience: `aitools install` orchestrators, Codex CLI users on macOS/Linux,
#     and automated test suites (tests/codex/test-setup-codex.sh).
#
# Preferred channel (Phase-2 approved, RFI e7bd-24):
#   Install: curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh
#   Upgrade: CODEX_NON_INTERACTIVE=1 codex update
#   Path:    $HOME/.local/bin/codex -> $CODEX_HOME/packages/standalone/current/bin/codex
#
# Platform: macOS and Linux (Windows lives in setup-codex.ps1).
# Install source and platform status: the /tool-registry skill, entry "codex",
# and reference/evaluations/codex-multiplatform-2026-12-29.md.
#
# Usage: setup-codex.sh [--dry-run] [--help]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_CODEX_INSTALL_SCRIPT  Optional local installer script path for
#                                 offline tests (skips curl download).
#   AITOOLS_CODEX_INSTALL_URL     Override installer URL (default:
#                                 https://chatgpt.com/codex/install.sh).

set -euo pipefail

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-codex"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use setup-codex.ps1."
        exit 1 ;;
esac

# --- Flag parsing ---
DRY_RUN=false
SHOW_HELP=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        --help|-h) SHOW_HELP=true ;;
        *)
            log_error "Unknown option: $arg (use --help for usage)"
            exit 2 ;;
    esac
done
if $SHOW_HELP; then
    printf '%s\n' \
        "Usage: setup-codex.sh [--dry-run] [--help]" \
        "" \
        "Installs or upgrades OpenAI Codex CLI via the official standalone installer on macOS and Linux." \
        "Safe to re-run -- upgrades via codex update on every run and enforces minVersion >= 0.39.0." \
        "" \
        "Options:" \
        "  --dry-run    Preview actions without installing, upgrading, or uninstalling (same as AITOOLS_DRY_RUN=1)" \
        "  --help, -h   Show this help message and exit 0"
    exit 0
fi
if [ "${AITOOLS_DRY_RUN:-}" = "1" ]; then
    DRY_RUN=true
fi

CODEX_MIN_VERSION="0.39.0"
CODEX_INSTALL_URL="${AITOOLS_CODEX_INSTALL_URL:-https://chatgpt.com/codex/install.sh}"
CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
STANDALONE_BIN_DIR="$HOME/.local/bin"
STANDALONE_BIN="$STANDALONE_BIN_DIR/codex"

# Keep OK status text at or under 30 chars (script-standards.md).
short_detail() {
    local text="$1"
    if [ "${#text}" -gt 30 ]; then
        printf '%s...' "${text:0:27}"
    else
        printf '%s' "$text"
    fi
}

# Log captured command output to deploy.log as detail lines (blank lines skipped).
write_output_detail() { # label, output
    local line
    while IFS= read -r line; do
        if [ -n "${line// /}" ]; then log_detail "$1: $line"; fi
    done <<< "$2"
}

# Canonicalize a directory path for reliable equality checks across symlinks (e.g. /var -> /private/var).
canon_dir() {
    local d="$1" out=""
    if [ -d "$d" ]; then
        out=$(cd "$d" && pwd -P) || out="$d"
        printf '%s' "$out"
    else
        printf '%s' "$d"
    fi
}

# Extract semver (X.Y.Z or X.Y.Z-prerelease) from `codex --version`.
# Returns 0 with version on stdout, or 1 on failure.
read_codex_version() { # [binary_path_or_name]
    local bin="${1:-codex}" out="" rc=0 ver=""
    out=$("$bin" --version 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
        ver=$(printf '%s\n' "$out" | perl -ne 'next if $done; if (/codex-cli\s+v?(\d+\.\d+\.\d+(?:-[0-9A-Za-z._-]+)?)/) { print "$1\n"; $done = 1 }')
    fi
    if [ -n "$ver" ]; then
        printf '%s' "$ver"
        return 0
    fi
    write_output_detail "codex --version (exit $rc)" "$out"
    return 1
}

# Return 0 when $1 >= $2 (semver comparison; prereleases sort below release of same X.Y.Z).
version_meets_min() { # version, min_version
    local ver="$1" min_ver="$2"
    local base pre m_base maj min pat mmaj mmin mpat rest
    base="${ver%%-*}"
    pre=""
    if [ "$base" != "$ver" ]; then
        pre="${ver#*-}"
    fi
    m_base="${min_ver%%-*}"

    case "$base" in
        *.*.*.*) return 1 ;;
        *.*.*) ;;
        *) return 1 ;;
    esac
    case "$m_base" in
        *.*.*.*) return 1 ;;
        *.*.*) ;;
        *) return 1 ;;
    esac

    maj="${base%%.*}"
    rest="${base#*.}"
    min="${rest%%.*}"
    pat="${rest#*.}"

    mmaj="${m_base%%.*}"
    rest="${m_base#*.}"
    mmin="${rest%%.*}"
    mpat="${rest#*.}"

    if [ -z "$maj" ] || [ -z "$min" ] || [ -z "$pat" ] || [ -z "$mmaj" ] || [ -z "$mmin" ] || [ -z "$mpat" ]; then
        return 1
    fi
    case "$maj$min$pat$mmaj$mmin$mpat" in
        ''|*[!0-9]*) return 1 ;;
    esac
    if [ "$((10#$maj))" -gt "$((10#$mmaj))" ]; then return 0; fi
    if [ "$((10#$maj))" -lt "$((10#$mmaj))" ]; then return 1; fi
    if [ "$((10#$min))" -gt "$((10#$mmin))" ]; then return 0; fi
    if [ "$((10#$min))" -lt "$((10#$mmin))" ]; then return 1; fi
    if [ "$((10#$pat))" -gt "$((10#$mpat))" ]; then return 0; fi
    if [ "$((10#$pat))" -lt "$((10#$mpat))" ]; then return 1; fi
    if [ -n "$pre" ]; then return 1; fi
    return 0
}

# True when $1 belongs to protected desktop apps or app-server-daemon (NEVER touch).
is_protected_desktop_codex() { # bin_path
    case "$1" in
        /Applications/ChatGPT.app/*|/Applications/Codex.app/*|*/packages/app-server-daemon/*)
            return 0 ;;
    esac
    if [ -L "$1" ]; then
        local t="" rc=0
        # 2>/dev/null: readlink failure handled via rc check below
        t=$(readlink "$1" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            case "$t" in
                /Applications/ChatGPT.app/*|/Applications/Codex.app/*|*/packages/app-server-daemon/*)
                    return 0 ;;
            esac
        fi
    fi
    return 1
}

# True when $1 is a symlink pointing into Homebrew Caskroom/Cellar for cask `codex`
# (strictly `codex`, NEVER `codex-app` or `chatgpt`).
is_brew_codex() { # bin_path
    local p="$1" target="" rc=0
    [ -n "$p" ] && [ -L "$p" ] || return 1
    if is_protected_desktop_codex "$p"; then return 1; fi
    # 2>/dev/null: readlink failure treated as non-brew; checked via rc
    target=$(readlink "$p" 2>/dev/null) || rc=$?
    [ "$rc" -eq 0 ] || return 1
    case "$target" in
        *Caskroom/codex/*|*Cellar/codex/*) return 0 ;;
    esac
    return 1
}

# True when $1 belongs to a global bun install of @openai/codex.
is_bun_codex() { # bin_path
    local p="$1" target="" rc=0 bun_root=""
    [ -n "$p" ] || return 1
    if is_protected_desktop_codex "$p" || is_brew_codex "$p"; then return 1; fi
    if [ -L "$p" ]; then
        # 2>/dev/null: readlink failure handled via rc check below
        target=$(readlink "$p" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            case "$target" in
                */install/global/node_modules/@openai/codex/*|*\.bun/*@openai/codex*) return 0 ;;
            esac
        fi
    fi
    bun_root="${BUN_INSTALL:-$HOME/.bun}"
    if [ -d "$bun_root/bin" ] && [ "$(canon_dir "$(dirname "$p")")" = "$(canon_dir "$bun_root/bin")" ]; then
        return 0
    fi
    return 1
}

# True when $1 belongs to a global npm install of @openai/codex.
is_npm_codex() { # bin_path
    local p="$1" target="" rc=0 npm_pref="" npm_pref_rc=0 list_out="" list_rc=0
    [ -n "$p" ] || return 1
    if is_protected_desktop_codex "$p" || is_brew_codex "$p" || is_bun_codex "$p"; then
        return 1
    fi
    if [ -L "$p" ]; then
        # 2>/dev/null: readlink failure handled via rc check below
        target=$(readlink "$p" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            case "$target" in
                *node_modules/@openai/codex/*|*node_modules/@openai/codex) return 0 ;;
            esac
        fi
    fi
    if command -v npm >/dev/null 2>&1; then
        # 2>/dev/null: npm prefix stderr ignored; checked via npm_pref_rc
        npm_pref=$(npm prefix -g 2>/dev/null) || npm_pref_rc=$?
        if [ "$npm_pref_rc" -eq 0 ] && [ -n "$npm_pref" ]; then
            if [ "$(canon_dir "$(dirname "$p")")" = "$(canon_dir "$npm_pref/bin")" ]; then
                list_out=$(npm ls -g --depth=0 @openai/codex 2>&1) || list_rc=$?
                if [ "$list_rc" -eq 0 ]; then
                    return 0
                fi
                write_output_detail "npm-ls-check (exit $list_rc)" "$list_out"
            fi
        fi
    fi
    return 1
}

# True when $1 is the preferred standalone Codex CLI binary.
is_standalone_codex() { # bin_path
    local p="$1" target="" rc=0
    [ -n "$p" ] || return 1
    if is_protected_desktop_codex "$p" || is_brew_codex "$p" || is_npm_codex "$p" || is_bun_codex "$p"; then
        return 1
    fi
    if [ -L "$p" ]; then
        # 2>/dev/null: readlink failure handled via rc check below
        target=$(readlink "$p" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            case "$target" in
                *packages/standalone/*) return 0 ;;
            esac
        fi
    fi
    if [ -x "$p" ] && [ -d "$CODEX_HOME_DIR/packages/standalone" ]; then
        if [ "$(canon_dir "$(dirname "$p")")" = "$(canon_dir "$STANDALONE_BIN_DIR")" ]; then
            return 0
        fi
    fi
    return 1
}

# True when a GUI browser opener is available (X11/Wayland display or macOS Aqua `open`).
has_gui_browser_capability() {
    if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
        return 0
    fi
    if command -v open >/dev/null 2>&1 && [ -d /System/Library/CoreServices ]; then
        return 0
    fi
    return 1
}

# Read-only post-install authentication check.
# NOTE: `codex login status` writes human status text strictly to STDERR
# (stdout is empty!), exiting 0 when logged in and 1 when not logged in.
check_codex_auth() { # codex_bin
    local bin="$1" auth_out="" auth_rc=0
    auth_out=$("$bin" login status 2>&1) || auth_rc=$?
    write_output_detail "codex login status (exit $auth_rc)" "$auth_out"
    if [ "$auth_rc" -eq 0 ]; then
        return 0
    fi
    if ! is_local_environment || ! has_gui_browser_capability; then
        write_action "codex" "not authenticated -- run: codex login --device-auth" \
            "codex login --device-auth -- authenticate Codex CLI (headless)"
    else
        write_action "codex" "not authenticated -- run: codex login" \
            "codex login -- authenticate Codex CLI"
    fi
    return 0
}

# Cleanup any temp installer files on exit or interrupt.
_CODEX_DL_TMP=""
_CODEX_CURL_ERR_TMP=""
_setup_codex_cleanup() {
    if [ -n "${_CODEX_DL_TMP:-}" ] && [ -e "$_CODEX_DL_TMP" ]; then
        if ! rm -f "$_CODEX_DL_TMP"; then log_detail "setup-codex: could not remove $_CODEX_DL_TMP"; fi
    fi
    if [ -n "${_CODEX_CURL_ERR_TMP:-}" ] && [ "$_CODEX_CURL_ERR_TMP" != "/dev/null" ] && [ -e "$_CODEX_CURL_ERR_TMP" ]; then
        if ! rm -f "$_CODEX_CURL_ERR_TMP"; then log_detail "setup-codex: could not remove $_CODEX_CURL_ERR_TMP"; fi
    fi
}
_setup_codex_on_signal() {
    local sig="$1"
    _setup_codex_cleanup
    trap - "$sig"
    kill -s "$sig" "$$"
}
trap _setup_codex_cleanup EXIT
trap '_setup_codex_on_signal INT' INT
trap '_setup_codex_on_signal TERM' TERM

# Run standalone installer (offline test override or official curl download)
# with CODEX_NON_INTERACTIVE=1. Sets INSTALL_RUN_OUT and INSTALL_RUN_RC.
INSTALL_RUN_OUT=""
INSTALL_RUN_RC=0
run_standalone_installer() {
    INSTALL_RUN_OUT=""
    INSTALL_RUN_RC=0
    local script_path="" dl_tmp="" curl_err_tmp="" curl_rc=0 curl_out="" tmp_dir=""
    tmp_dir="${TMPDIR:-/tmp}"
    tmp_dir="${tmp_dir%/}"

    if [ -n "${AITOOLS_CODEX_INSTALL_SCRIPT:-}" ]; then
        if [ ! -f "$AITOOLS_CODEX_INSTALL_SCRIPT" ]; then
            INSTALL_RUN_RC=1
            write_error "codex" "Codex CLI install failed" "AITOOLS_CODEX_INSTALL_SCRIPT not found: $AITOOLS_CODEX_INSTALL_SCRIPT"
            return 1
        fi
        script_path="$AITOOLS_CODEX_INSTALL_SCRIPT"
        log "Installing Codex CLI via standalone installer ($script_path)..."
    else
        if ! command -v curl >/dev/null 2>&1; then
            INSTALL_RUN_RC=1
            write_error "codex" "curl not found" "curl is required to download $CODEX_INSTALL_URL"
            write_summary ACTION "" "Install curl and re-run aitools install"
            return 1
        fi
        if ! dl_tmp=$(mktemp "${tmp_dir}/codex-install.XXXXXX" 2>&1); then
            INSTALL_RUN_RC=1
            write_error "codex" "Codex CLI install failed" "mktemp failed for installer download: $dl_tmp"
            return 1
        fi
        _CODEX_DL_TMP="$dl_tmp"
        if ! curl_err_tmp=$(mktemp "${tmp_dir}/codex-curl-err.XXXXXX" 2>&1); then
            log_detail "setup-codex: mktemp failed for curl stderr ($curl_err_tmp)"
            curl_err_tmp="/dev/null"
        else
            _CODEX_CURL_ERR_TMP="$curl_err_tmp"
        fi
        log "Downloading Codex CLI standalone installer from $CODEX_INSTALL_URL..."
        curl_rc=0
        curl -fsSL "$CODEX_INSTALL_URL" -o "$dl_tmp" 2>"$curl_err_tmp" || curl_rc=$?
        if [ "$curl_rc" -ne 0 ]; then
            if [ "$curl_err_tmp" != "/dev/null" ]; then
                # 2>/dev/null: fallback to empty string if temp file unreadable; curl_rc tracks failure
                curl_out=$(cat "$curl_err_tmp" 2>/dev/null) || curl_out=""
            fi
            if [ -n "$dl_tmp" ] && ! rm -f "$dl_tmp"; then log_detail "setup-codex: could not remove $dl_tmp"; fi
            _CODEX_DL_TMP=""
            if [ -n "$curl_err_tmp" ] && [ "$curl_err_tmp" != "/dev/null" ] && ! rm -f "$curl_err_tmp"; then log_detail "setup-codex: could not remove $curl_err_tmp"; fi
            _CODEX_CURL_ERR_TMP=""
            INSTALL_RUN_RC="$curl_rc"
            write_error "codex" "Codex CLI download failed (exit $curl_rc)" "$(error_reason "$curl_out" "$curl_rc")"
            return 1
        fi
        if [ -n "$curl_err_tmp" ] && [ "$curl_err_tmp" != "/dev/null" ] && ! rm -f "$curl_err_tmp"; then
            log_detail "setup-codex: could not remove $curl_err_tmp"
        fi
        _CODEX_CURL_ERR_TMP=""
        script_path="$dl_tmp"
        log "Running Codex CLI standalone installer (CODEX_NON_INTERACTIVE=1)..."
    fi

    INSTALL_RUN_OUT=$(CODEX_NON_INTERACTIVE=1 sh "$script_path" 2>&1) || INSTALL_RUN_RC=$?
    if [ -n "$dl_tmp" ] && ! rm -f "$dl_tmp"; then
        log_detail "setup-codex: could not remove $dl_tmp"
    fi
    _CODEX_DL_TMP=""
    if [ "$INSTALL_RUN_RC" -ne 0 ]; then
        write_error "codex" "Codex CLI install script failed (exit $INSTALL_RUN_RC)" "$(error_reason "$INSTALL_RUN_OUT" "$INSTALL_RUN_RC")"
        return 1
    fi
    write_output_detail "codex-install" "$INSTALL_RUN_OUT"
    return 0
}

# Remove detected non-preferred CLI channels ONLY AFTER standalone binary has been
# verified working and >= CODEX_MIN_VERSION. NEVER touches /Applications/ChatGPT.app,
# /Applications/Codex.app, Homebrew casks chatgpt/codex-app, or app-server-daemon.
MIGRATED_ANY=false
cleanup_non_preferred_channels() {
    local u_rc=0 u_out=""
    if $HAS_BREW_CODEX; then
        if command -v brew >/dev/null 2>&1; then
            log "Removing non-preferred Homebrew cask codex (preserving ChatGPT.app / Codex.app)..."
            u_rc=0
            u_out=$(brew uninstall --cask codex 2>&1) || u_rc=$?
            if [ "$u_rc" -ne 0 ]; then
                write_warn "codex" "brew uninstall --cask codex failed: $(error_reason "$u_out" "$u_rc")"
            else
                write_output_detail "brew-uninstall-codex" "$u_out"
                MIGRATED_ANY=true
            fi
        else
            write_warn "codex" "brew not found on PATH to uninstall non-preferred Homebrew cask codex"
        fi
    fi
    if $HAS_NPM_CODEX; then
        if command -v npm >/dev/null 2>&1; then
            log "Removing non-preferred global npm @openai/codex..."
            u_rc=0
            u_out=$(npm uninstall -g @openai/codex 2>&1) || u_rc=$?
            if [ "$u_rc" -ne 0 ]; then
                write_warn "codex" "npm uninstall -g @openai/codex failed: $(error_reason "$u_out" "$u_rc")"
            else
                write_output_detail "npm-uninstall-codex" "$u_out"
                MIGRATED_ANY=true
            fi
        else
            write_warn "codex" "npm not found on PATH to uninstall non-preferred global @openai/codex"
        fi
    fi
    if $HAS_BUN_CODEX; then
        if command -v bun >/dev/null 2>&1; then
            log "Removing non-preferred global bun @openai/codex..."
            u_rc=0
            u_out=$(bun remove -g @openai/codex 2>&1) || u_rc=$?
            if [ "$u_rc" -ne 0 ]; then
                write_warn "codex" "bun remove -g @openai/codex failed: $(error_reason "$u_out" "$u_rc")"
            else
                write_output_detail "bun-remove-codex" "$u_out"
                MIGRATED_ANY=true
            fi
        else
            write_warn "codex" "bun not found on PATH to remove non-preferred global @openai/codex"
        fi
    fi
    hash -r
    return 0
}

# Verify PATH resolution, absence of shadowing, valid version >= minVersion,
# emit OK summary, and run post-install auth check.
verify_and_finalize_codex() { # verb ("installed"|"upgraded"|"uptodate"|"migrated"), prev_ver, expected_standalone_bin
    local verb="$1" prev="$2" expected="$3"
    local resolved="" ver="" ver_rc=0
    hash -r
    # 2>/dev/null: command -v exits 1 when binary is not on PATH; checked via [ -n "$resolved" ]
    resolved=$(command -v codex 2>/dev/null) || resolved=""
    if [ -z "$resolved" ]; then
        write_error "codex" "installed but not on PATH" "standalone binary at ${expected:-$STANDALONE_BIN} is not on PATH"
        write_summary ACTION "" "Add ~/.local/bin to PATH and restart your shell or AI harness"
        return 1
    fi
    if ! is_standalone_codex "$resolved"; then
        write_error "codex" "shadowed" "command -v codex resolves to $resolved instead of standalone (${expected:-$STANDALONE_BIN})"
        write_summary ACTION "" "Remove $resolved or place ~/.local/bin ahead of it in PATH"
        return 1
    fi
    ver=$(read_codex_version "$resolved") || ver_rc=$?
    if [ "$ver_rc" -ne 0 ] || [ -z "$ver" ]; then
        write_error "codex" "verification failed" "codex --version did not return a valid version"
        return 1
    fi
    if ! version_meets_min "$ver" "$CODEX_MIN_VERSION"; then
        write_error "codex" "blocked version ($ver < $CODEX_MIN_VERSION)" \
            "Codex CLI <= 0.38.0 is blocked (CVE-2025-59532 / CVE-2025-61260); minimum version is $CODEX_MIN_VERSION"
        write_summary ACTION "" "Upgrade Codex CLI to >= $CODEX_MIN_VERSION via: codex update"
        return 1
    fi

    case "$verb" in
        migrated)
            log_ok "Migrated Codex CLI to standalone ($ver)" ;;
        uptodate)
            log_ok "Codex CLI already up to date ($ver)" ;;
        upgraded)
            if [ -n "$prev" ] && [ "$prev" != "$ver" ]; then
                log_ok "Upgraded Codex CLI ($prev -> $ver)"
            else
                log_ok "Codex CLI $ver"
            fi ;;
        *)
            log_ok "Codex CLI installed ($ver)" ;;
    esac
    log "Install path: $resolved"
    write_summary OK "codex" "$(short_detail "$ver")"
    check_codex_auth "$resolved"
    return 0
}

# --- Main ---
if $DRY_RUN; then
    log "[DRY RUN] Preview mode -- nothing will be installed, upgraded, or uninstalled"
fi

# 1. Inspect current state (read-only)
PATH_CODEX=""
# 2>/dev/null: command -v exits 1 when codex is absent; checked via [ -n "$PATH_CODEX" ]
PATH_CODEX=$(command -v codex 2>/dev/null) || PATH_CODEX=""

STANDALONE_FOUND=""
if [ -n "$PATH_CODEX" ] && is_standalone_codex "$PATH_CODEX"; then
    STANDALONE_FOUND="$PATH_CODEX"
elif [ -x "$STANDALONE_BIN" ] && is_standalone_codex "$STANDALONE_BIN"; then
    STANDALONE_FOUND="$STANDALONE_BIN"
fi

HAS_BREW_CODEX=false
if [ -n "$PATH_CODEX" ] && is_brew_codex "$PATH_CODEX"; then
    HAS_BREW_CODEX=true
fi
if command -v brew >/dev/null 2>&1; then
    brew_list_rc=0
    brew_list_out=""
    brew_list_out=$(brew list --cask codex 2>&1) || brew_list_rc=$?
    if [ "$brew_list_rc" -eq 0 ]; then
        HAS_BREW_CODEX=true
    else
        write_output_detail "brew-cask-codex-check (exit $brew_list_rc)" "$brew_list_out"
    fi
fi

HAS_NPM_CODEX=false
if [ -n "$PATH_CODEX" ] && is_npm_codex "$PATH_CODEX"; then
    HAS_NPM_CODEX=true
fi
if ! $HAS_NPM_CODEX && command -v npm >/dev/null 2>&1; then
    npm_list_rc=0
    npm_list_out=""
    npm_list_out=$(npm ls -g --depth=0 @openai/codex 2>&1) || npm_list_rc=$?
    if [ "$npm_list_rc" -eq 0 ]; then
        HAS_NPM_CODEX=true
    else
        write_output_detail "npm-ls-codex-check (exit $npm_list_rc)" "$npm_list_out"
    fi
fi

HAS_BUN_CODEX=false
if [ -n "$PATH_CODEX" ] && is_bun_codex "$PATH_CODEX"; then
    HAS_BUN_CODEX=true
fi
if ! $HAS_BUN_CODEX && command -v bun >/dev/null 2>&1; then
    bun_list_rc=0
    bun_list_out=""
    bun_list_out=$(bun pm ls -g 2>&1) || bun_list_rc=$?
    if [ "$bun_list_rc" -eq 0 ]; then
        if printf '%s\n' "$bun_list_out" | grep -F '@openai/codex' >/dev/null; then
            HAS_BUN_CODEX=true
        fi
    else
        write_output_detail "bun-pm-ls-check (exit $bun_list_rc)" "$bun_list_out"
    fi
fi

NON_PREF_LIST=""
if $HAS_BREW_CODEX; then NON_PREF_LIST="${NON_PREF_LIST:+$NON_PREF_LIST, }brew"; fi
if $HAS_NPM_CODEX;  then NON_PREF_LIST="${NON_PREF_LIST:+$NON_PREF_LIST, }npm"; fi
if $HAS_BUN_CODEX;  then NON_PREF_LIST="${NON_PREF_LIST:+$NON_PREF_LIST, }bun"; fi

# 2. Dry-run preview
if $DRY_RUN; then
    install_desc="curl -fsSL $CODEX_INSTALL_URL | CODEX_NON_INTERACTIVE=1 sh"
    if [ -n "${AITOOLS_CODEX_INSTALL_SCRIPT:-}" ]; then
        install_desc="CODEX_NON_INTERACTIVE=1 sh $AITOOLS_CODEX_INSTALL_SCRIPT"
    fi
    if [ -n "$STANDALONE_FOUND" ] && [ -n "$NON_PREF_LIST" ]; then
        cur_ver=""
        cur_ver=$(read_codex_version "$STANDALONE_FOUND") || cur_ver=""
        log "[DRY RUN] Would run: CODEX_NON_INTERACTIVE=1 codex update (current: ${cur_ver:-unknown})"
        log "[DRY RUN] Would remove non-preferred channel(s): $NON_PREF_LIST (preserving ChatGPT.app, Codex.app, and app-server-daemon)"
        write_summary OK "codex" "dry-run: would migrate"
    elif [ -n "$STANDALONE_FOUND" ]; then
        cur_ver=""
        cur_ver=$(read_codex_version "$STANDALONE_FOUND") || cur_ver=""
        log "[DRY RUN] Would run: CODEX_NON_INTERACTIVE=1 codex update (current: ${cur_ver:-unknown})"
        write_summary OK "codex" "dry-run: would upgrade"
    elif [ -n "$NON_PREF_LIST" ]; then
        log "[DRY RUN] Would install standalone Codex CLI ($install_desc) and then uninstall non-preferred channel(s): $NON_PREF_LIST (install-first; preserving ChatGPT.app, Codex.app, and app-server-daemon)"
        write_summary OK "codex" "dry-run: would migrate"
    else
        if [ -n "$PATH_CODEX" ]; then
            log "[DRY RUN] Non-standalone binary at $PATH_CODEX (will not delete); would run: $install_desc"
        else
            log "[DRY RUN] Would run: $install_desc"
        fi
        write_summary OK "codex" "dry-run: would install"
    fi
elif [ -n "$STANDALONE_FOUND" ]; then
    # 3A. Standalone already installed -> rerun upgrade via `codex update`
    prev_ver=""
    prev_ver=$(read_codex_version "$STANDALONE_FOUND") || prev_ver=""
    log "Codex CLI (${prev_ver:-unknown}) already installed via standalone channel -- running codex update..."

    upg_rc=0
    upg_out=$(CODEX_NON_INTERACTIVE=1 "$STANDALONE_FOUND" update 2>&1) || upg_rc=$?
    hash -r

    if [ "$upg_rc" -ne 0 ]; then
        still_ver=""
        still_ver=$(read_codex_version "$STANDALONE_FOUND") || still_ver=""
        if [ -n "$still_ver" ] && version_meets_min "$still_ver" "$CODEX_MIN_VERSION"; then
            post_path=""
            # 2>/dev/null: command -v exits 1 when not on PATH; checked via [ -n "$post_path" ]
            post_path=$(command -v codex 2>/dev/null) || post_path=""
            if [ -z "$post_path" ]; then
                write_warn "codex" "codex update failed (exit $upg_rc): $(error_reason "$upg_out" "$upg_rc")"
                write_error "codex" "installed but not on PATH" "standalone binary at $STANDALONE_FOUND is not on PATH"
                write_summary ACTION "" "Add ~/.local/bin to PATH and restart your shell or AI harness"
            elif ! is_standalone_codex "$post_path"; then
                write_warn "codex" "codex update failed (exit $upg_rc): $(error_reason "$upg_out" "$upg_rc")"
                write_error "codex" "shadowed" "command -v codex resolves to $post_path instead of standalone ($STANDALONE_FOUND)"
                write_summary ACTION "" "Remove $post_path or place ~/.local/bin ahead of it in PATH"
            else
                # Standard 3: existing standalone binary works and >= minVersion -> WARN + OK (exit 0)
                write_warn "codex" "codex update failed (exit $upg_rc): $(error_reason "$upg_out" "$upg_rc")"
                write_summary OK "codex" "$(short_detail "$still_ver")"
                check_codex_auth "$post_path"
            fi
        elif [ -n "$still_ver" ]; then
            write_error "codex" "codex update failed on blocked version ($still_ver < $CODEX_MIN_VERSION)" "$(error_reason "$upg_out" "$upg_rc")"
            write_summary ACTION "" "Upgrade Codex CLI to >= $CODEX_MIN_VERSION (curl -fsSL $CODEX_INSTALL_URL | CODEX_NON_INTERACTIVE=1 sh)"
        else
            write_error "codex" "codex update failed" "$(error_reason "$upg_out" "$upg_rc")"
        fi
    else
        write_output_detail "codex-update" "$upg_out"
        post_ver=""
        post_ver_rc=0
        post_ver=$(read_codex_version "$STANDALONE_FOUND") || post_ver_rc=$?
        if [ "$post_ver_rc" -ne 0 ] || [ -z "$post_ver" ]; then
            write_error "codex" "verification failed after update" "codex --version did not return a valid version"
        elif ! version_meets_min "$post_ver" "$CODEX_MIN_VERSION"; then
            write_error "codex" "blocked version ($post_ver < $CODEX_MIN_VERSION)" \
                "Codex CLI <= 0.38.0 is blocked (CVE-2025-59532 / CVE-2025-61260); minimum version is $CODEX_MIN_VERSION"
            write_summary ACTION "" "Upgrade Codex CLI to >= $CODEX_MIN_VERSION via: codex update"
        else
            if [ -n "$NON_PREF_LIST" ]; then
                write_warn "codex" "detected non-preferred Codex CLI channel(s) ($NON_PREF_LIST) -- removing after standalone verification"
                cleanup_non_preferred_channels
            fi
            if $MIGRATED_ANY; then
                verify_and_finalize_codex "migrated" "$prev_ver" "$STANDALONE_FOUND" || true # errors already recorded via write_error
            elif [ -n "$prev_ver" ] && [ "$prev_ver" = "$post_ver" ]; then
                verify_and_finalize_codex "uptodate" "$prev_ver" "$STANDALONE_FOUND" || true # errors already recorded via write_error
            else
                verify_and_finalize_codex "upgraded" "$prev_ver" "$STANDALONE_FOUND" || true # errors already recorded via write_error
            fi
        fi
    fi
else
    # 3B. Fresh install OR install-first migration from non-preferred channel(s)
    if [ -n "$NON_PREF_LIST" ]; then
        write_warn "codex" "detected non-preferred Codex CLI channel(s) ($NON_PREF_LIST) -- migrating to standalone installer (install-first)"
    elif [ -n "$PATH_CODEX" ]; then
        log "Found non-standalone codex at $PATH_CODEX (unknown/external source -- will not delete)"
    fi

    if run_standalone_installer; then
        hash -r
        new_standalone=""
        if [ -x "$STANDALONE_BIN" ] && is_standalone_codex "$STANDALONE_BIN"; then
            new_standalone="$STANDALONE_BIN"
        else
            # 2>/dev/null: command -v exits 1 when not on PATH; checked right below
            cand=$(command -v codex 2>/dev/null) || cand=""
            if [ -n "$cand" ] && is_standalone_codex "$cand"; then
                new_standalone="$cand"
            fi
        fi

        if [ -z "$new_standalone" ]; then
            write_error "codex" "verification failed after install" "standalone binary not found at $STANDALONE_BIN after installer succeeded"
        else
            new_ver=""
            new_ver_rc=0
            new_ver=$(read_codex_version "$new_standalone") || new_ver_rc=$?
            if [ "$new_ver_rc" -ne 0 ] || [ -z "$new_ver" ]; then
                write_error "codex" "verification failed after install" "standalone binary $new_standalone did not respond to --version"
            elif ! version_meets_min "$new_ver" "$CODEX_MIN_VERSION"; then
                # Install-first safety: do NOT uninstall non-preferred channels when standalone is blocked!
                write_error "codex" "blocked version ($new_ver < $CODEX_MIN_VERSION)" \
                    "Codex CLI <= 0.38.0 is blocked (CVE-2025-59532 / CVE-2025-61260); minimum version is $CODEX_MIN_VERSION"
                write_summary ACTION "" "Upgrade Codex CLI to >= $CODEX_MIN_VERSION via: codex update"
            else
                if [ -n "$NON_PREF_LIST" ]; then
                    cleanup_non_preferred_channels
                fi
                if $MIGRATED_ANY; then
                    verify_and_finalize_codex "migrated" "" "$new_standalone" || true # errors already recorded via write_error
                else
                    verify_and_finalize_codex "installed" "" "$new_standalone" || true # errors already recorded via write_error
                fi
            fi
        fi
    fi
fi

# --- Exit ---
if [ "$ERRORS" -gt 0 ]; then
    log "FAILED with $ERRORS error(s). See log: $LOG_FILE" "error"
    exit 1
elif [ "$WARNINGS" -gt 0 ]; then
    log "COMPLETED with $WARNINGS warning(s)" "warn"
    exit 0
else
    log "COMPLETED successfully" "ok"
    exit 0
fi
