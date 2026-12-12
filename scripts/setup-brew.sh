#!/usr/bin/env bash
# setup-brew.sh -- Installs/updates Homebrew (brew) on macOS; reports n/a on Linux.
# Safe to re-run -- detects existing Homebrew (on PATH or at standard prefixes) and
# runs `brew update` only (never global `brew upgrade`, per commander decision 2026-12-12).
#
# Platform: macOS (supported) and Linux (n/a -- Homebrew is macOS-only in aitools).
# Install source and platform status: the /tool-registry skill, entry "brew"
# (official docs: https://docs.brew.sh/Installation, verified 2026-12-12).
#
# Usage: setup-brew.sh [--dry-run]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_BREW_INSTALL_URL   Installer script URL
#                              (default: https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)
#   AITOOLS_BREW_KNOWN_PATHS   Colon-separated fallback brew binary paths
#                              (default: /opt/homebrew/bin/brew:/usr/local/bin/brew; empty disables fallback)

set -euo pipefail

# --- Flag parsing ---
DRY_RUN=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
    esac
done
if [ "${AITOOLS_DRY_RUN:-}" = "1" ]; then
    DRY_RUN=true
fi

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-brew"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use setup-brew.ps1."
        exit 1 ;;
esac

# Keep OK status text at or under 30 chars (script-standards.md).
short_detail() {
    local text="$1"
    if [ "${#text}" -gt 30 ]; then
        printf '%s...' "${text:0:27}"
    else
        printf '%s' "$text"
    fi
}

# Extract bare Homebrew version from captured `brew --version` output:
# prefer the first `^Homebrew ` line (ignoring any stderr warnings ahead of it),
# falling back to line 1 only when no `^Homebrew ` line is present.
parse_brew_version_output() {
    local out="$1" ver=""
    ver=$(printf '%s\n' "$out" | sed -n 's/^Homebrew //p' | sed -n '1p')
    if [ -z "$ver" ]; then
        ver=$(printf '%s\n' "$out" | sed -n '1p')
    fi
    printf '%s' "$ver"
}

# Read bare Homebrew version from `brew --version` (e.g. "Homebrew 7.0.21" -> "7.0.21").
read_brew_version() {
    local bin="$1" out=""
    # 2>/dev/null: version probe stderr ignored; empty output handled by caller fallback
    out=$("$bin" --version 2>/dev/null) || out=""
    parse_brew_version_output "$out"
}

# Discover brew on PATH or at verified macOS known prefixes (sets BREW_BIN).
# Verified: 2026-12-12 (v7.0.21) on Apple Silicon (/opt/homebrew/bin/brew);
# Intel default (/usr/local/bin/brew, # UNVERIFIED on live Intel Mac) per https://docs.brew.sh/Installation.
discover_brew() {
    BREW_BIN=""
    hash -r
    # 2>/dev/null: command -v returns 1 when brew is not on PATH; handled by fallback loop below
    if BREW_BIN=$(command -v brew 2>/dev/null); then
        return 0
    fi
    local rest="$BREW_KNOWN_PATHS" cand="" se_out="" se_rc=0 se_err_file="" se_err_mk_rc=0 se_err_line=""
    while [ -n "$rest" ]; do
        case "$rest" in
            *:*) cand="${rest%%:*}"; rest="${rest#*:}" ;;
            *)   cand="$rest"; rest="" ;;
        esac
        [ -n "$cand" ] || continue
        if [ -x "$cand" ]; then
            log "Found Homebrew off-PATH at $cand -- loading brew shellenv"
            se_rc=0
            se_out=""
            se_err_file=""
            se_err_mk_rc=0
            se_err_file=$(mktemp "${TMPDIR:-/tmp}/setup-brew-se.XXXXXX" 2>&1) || se_err_mk_rc=$?
            if [ "$se_err_mk_rc" -ne 0 ] || [ -z "$se_err_file" ]; then
                log_detail "setup-brew: mktemp failed for shellenv stderr ($se_err_file)"
                se_err_file=""
            fi
            if [ -n "$se_err_file" ]; then
                se_out=$("$cand" shellenv 2>"$se_err_file") || se_rc=$?
                if [ -s "$se_err_file" ]; then
                    while IFS= read -r se_err_line; do
                        if [ -n "$se_err_line" ]; then log_detail "setup-brew: $cand shellenv stderr: $se_err_line"; fi
                    done < "$se_err_file"
                fi
                if ! rm -f "$se_err_file"; then log_detail "setup-brew: could not remove $se_err_file"; fi
            else
                # 2>/dev/null: mktemp unavailable; stderr discarded so it is never eval'd, checked via se_rc
                se_out=$("$cand" shellenv 2>/dev/null) || se_rc=$?
            fi
            if [ "$se_rc" -eq 0 ] && [ -n "$se_out" ]; then
                if eval "$se_out"; then
                    hash -r
                else
                    log_detail "setup-brew: eval of $cand shellenv failed -- falling back to PATH prepend"
                    export PATH="$(dirname "$cand"):$PATH"
                    hash -r
                fi
            else
                log_detail "setup-brew: $cand shellenv failed (exit $se_rc)"
                export PATH="$(dirname "$cand"):$PATH"
                hash -r
            fi
            # 2>/dev/null: command -v re-check after shellenv; falls back to $cand
            if BREW_BIN=$(command -v brew 2>/dev/null); then
                return 0
            fi
            BREW_BIN="$cand"
            return 0
        fi
    done
    return 1
}

if ! $IS_MACOS; then
    if $DRY_RUN; then
        log "[DRY RUN] Preview mode -- nothing to install on this platform"
    fi
    log "n/a on $AITOOLS_PLATFORM: Homebrew is macOS-only in aitools; nothing changed"
    write_summary OK "brew" "n/a ($AITOOLS_PLATFORM)"
else
    if $DRY_RUN; then
        log "[DRY RUN] Preview mode -- nothing will be installed or updated"
    fi

    BREW_INSTALL_URL="${AITOOLS_BREW_INSTALL_URL:-https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh}"
    BREW_KNOWN_PATHS="${AITOOLS_BREW_KNOWN_PATHS-/opt/homebrew/bin/brew:/usr/local/bin/brew}"

    BREW_BIN=""
    # || true: discover_brew returns 1 when brew is not installed; checked via [ -n "$BREW_BIN" ]
    discover_brew || true

    if [ -n "$BREW_BIN" ]; then
        brew_ver=$(read_brew_version "$BREW_BIN")
        log_ok "Homebrew already installed (${brew_ver:-unknown})"
        log "Install path: $BREW_BIN"

        if $DRY_RUN; then
            log "[DRY RUN] Would run: brew update (current: ${brew_ver:-unknown})"
            write_summary OK "brew" "dry-run: would update"
        else
            log "Updating Homebrew (brew update)..."
            update_rc=0
            update_out=$("$BREW_BIN" update 2>&1) || update_rc=$?
            if [ "$update_rc" -ne 0 ]; then
                # Existing brew still works: a warning, not an error (Standard 3)
                write_warn "brew" "brew update failed (exit $update_rc): $(error_reason "$update_out" "$update_rc")"
            else
                if [ -n "$update_out" ]; then
                    while IFS= read -r line; do
                        if [ -n "$line" ]; then log "$line"; fi
                    done <<< "$update_out"
                fi
                if printf '%s\n' "$update_out" | grep -i 'already up.to.date' >/dev/null; then
                    log_ok "Homebrew already up to date"
                else
                    log_ok "Homebrew updated"
                fi
            fi

            ver_rc=0
            ver_out=$("$BREW_BIN" --version 2>&1) || ver_rc=$?
            if [ "$ver_rc" -eq 0 ]; then
                brew_ver=$(parse_brew_version_output "$ver_out")
                log_ok "Homebrew ${brew_ver:-unknown}"
                write_summary OK "brew" "$(short_detail "${brew_ver:-installed}")"
            else
                write_error "brew" "version check failed after update" "$(error_reason "$ver_out" "$ver_rc")"
            fi
        fi
    else
        if $DRY_RUN; then
            log "[DRY RUN] Would install Homebrew via official installer ($BREW_INSTALL_URL)"
            write_summary OK "brew" "dry-run: would install"
        elif ! command -v curl >/dev/null 2>&1; then
            write_error "brew" "cannot install Homebrew" "curl not found on PATH"
        else
            log "Installing Homebrew via official installer ($BREW_INSTALL_URL)..."
            brew_dl=""
            dl_mk_rc=0
            brew_dl=$(mktemp "${TMPDIR:-/tmp}/setup-brew-dl.XXXXXX" 2>&1) || dl_mk_rc=$?
            if [ "$dl_mk_rc" -ne 0 ] || [ -z "$brew_dl" ]; then
                write_error "brew" "cannot create temp file for installer" "$(error_reason "$brew_dl" "$dl_mk_rc")"
            else
                curl_rc=0
                curl_out=$(curl -fsSL "$BREW_INSTALL_URL" -o "$brew_dl" 2>&1) || curl_rc=$?
                if [ "$curl_rc" -ne 0 ]; then
                    if ! rm -f "$brew_dl"; then log_detail "setup-brew: could not remove $brew_dl"; fi
                    write_error "brew" "Homebrew installer download failed (exit $curl_rc)" "$(error_reason "$curl_out" "$curl_rc")"
                else
                    brew_noninteractive=false
                    if [ "${AITOOLS_FORCE:-}" = "1" ] || ! tty_interactive; then
                        brew_noninteractive=true
                    fi
                    inst_rc=0
                    inst_out=""
                    if $brew_noninteractive; then
                        log "Running Homebrew installer with NONINTERACTIVE=1..."
                        inst_out=$(NONINTERACTIVE=1 /bin/bash "$brew_dl" 2>&1) || inst_rc=$?
                    else
                        # Interactive: Homebrew's installer prompts on the terminal (sudo/RETURN)
                        log "Running Homebrew installer..."
                        /bin/bash "$brew_dl" </dev/tty >/dev/tty 2>&1 || inst_rc=$?
                    fi
                    if ! rm -f "$brew_dl"; then log_detail "setup-brew: could not remove $brew_dl"; fi

                    if [ "$inst_rc" -ne 0 ]; then
                        write_error "brew" "Homebrew install failed (exit $inst_rc)" "$(error_reason "$inst_out" "$inst_rc")"
                    else
                        if [ -n "$inst_out" ]; then
                            while IFS= read -r line; do
                                if [ -n "$line" ]; then log "$line"; fi
                            done <<< "$inst_out"
                        fi
                        BREW_BIN=""
                        # || true: discover_brew returns 1 when brew is still missing; checked below
                        discover_brew || true
                        if [ -n "$BREW_BIN" ]; then
                            ver_rc=0
                            ver_out=$("$BREW_BIN" --version 2>&1) || ver_rc=$?
                            if [ "$ver_rc" -eq 0 ]; then
                                brew_ver=$(parse_brew_version_output "$ver_out")
                                log_ok "Homebrew installed (${brew_ver:-unknown})"
                                log "Install path: $BREW_BIN"
                                write_summary OK "brew" "$(short_detail "${brew_ver:-installed}")"
                            else
                                write_error "brew" "version check failed after install" "$(error_reason "$ver_out" "$ver_rc")"
                            fi
                        else
                            write_error "brew" "installed but not on PATH" "brew not found on PATH or standard Homebrew prefixes after install"
                            write_summary ACTION "" "Add /opt/homebrew/bin (Apple Silicon) or /usr/local/bin (Intel) to PATH -- then re-run aitools install"
                        fi
                    fi
                fi
            fi
        fi
    fi
fi

# --- Exit ---
if [ "$ERRORS" -gt 0 ]; then
    log "FAILED with $ERRORS error(s)" "error"
    exit 1
elif [ "$WARNINGS" -gt 0 ]; then
    log "COMPLETED with $WARNINGS warning(s)" "warn"
    exit 0
else
    log "COMPLETED successfully" "ok"
    exit 0
fi
