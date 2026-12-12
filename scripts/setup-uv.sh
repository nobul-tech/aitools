#!/usr/bin/env bash
# setup-uv.sh -- Installs/updates uv (fast Python package installer)
# Safe to re-run -- detects existing install and upgrades as needed.
#
# macOS: Uses Homebrew (preferred). When a non-Homebrew install (such as
#        ~/.local/bin/uv) shadows Homebrew, installs/upgrades Homebrew uv first,
#        verifies it works, and then removes the shadowing user binary so
#        Homebrew uv wins on PATH.
# Linux: Upgrades existing installs via `uv self update` when Homebrew is absent
#        (or via Homebrew when installed under `brew --prefix`).
#
# See the /tool-registry skill for install source details.

set -euo pipefail

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-uv"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use ${SCRIPT_NAME}.ps1 instead."
        exit 1 ;;
esac

# --- Install/update ---
if command -v uv >/dev/null 2>&1; then
    uv_path=$(command -v uv)
    BREW_PREFIX=""
    if command -v brew >/dev/null 2>&1; then
        # 2>/dev/null: brew --prefix probe; empty string falls through cleanly below
        BREW_PREFIX=$(brew --prefix 2>/dev/null || echo "")
    fi

    is_brew_uv=0
    if [ -n "$BREW_PREFIX" ] && [[ "$uv_path" == "$BREW_PREFIX/"* ]]; then
        is_brew_uv=1
    elif [ -z "$BREW_PREFIX" ] && command -v brew >/dev/null 2>&1 && { [[ "$uv_path" == /opt/homebrew/* ]] || [[ "$uv_path" == /usr/local/* ]]; }; then
        is_brew_uv=1
    fi

    if [ "$is_brew_uv" -eq 1 ]; then
        log "uv already installed via Homebrew -- upgrading..."
        # The exit code is kept (C-F2); the output grep stays for brew upgrade (Standard 3)
        UPGRADE_RC=0
        UPGRADE_OUTPUT=$(brew upgrade uv 2>&1) || UPGRADE_RC=$?
        if [ "$UPGRADE_RC" -eq 0 ] && printf '%s\n' "$UPGRADE_OUTPUT" | grep -i 'already installed\|up.to.date\|No available upgrade' >/dev/null; then
            log_ok "uv already up to date"
            UV_VERSION=$(uv --version 2>/dev/null || echo "version unknown")
            write_summary OK "uv" "$UV_VERSION"
        elif [ "$UPGRADE_RC" -ne 0 ] || printf '%s\n' "$UPGRADE_OUTPUT" | grep -i 'error\|fatal' >/dev/null; then
            # The installed uv still works: a warning, not an error (Standard 3).
            # error_reason logs the output as detail lines.
            # 2>/dev/null: version probe only; falls back to a placeholder string
            UV_VERSION=$(uv --version 2>/dev/null || echo "version unknown")
            write_warn "uv" "brew upgrade failed: $(error_reason "$UPGRADE_OUTPUT" "$UPGRADE_RC")"
            write_summary OK "uv" "$UV_VERSION"
        else
            printf '%s\n' "$UPGRADE_OUTPUT" | while IFS= read -r line; do log "$line"; done
            UV_VERSION=$(uv --version 2>/dev/null || echo "version unknown")
            log_ok "$UV_VERSION"
            write_summary OK "uv" "$UV_VERSION"
        fi
    else
        # 2>/dev/null: version probe only; falls back to a placeholder string
        UV_VERSION=$(uv --version 2>/dev/null || echo "version unknown")
        if ! command -v brew >/dev/null 2>&1; then
            # Linux / non-Homebrew environment: upgrade via `uv self update`
            log "uv found at $uv_path (Homebrew unavailable) -- upgrading via 'uv self update'..."
            SELF_RC=0
            SELF_OUT=$(uv self update 2>&1) || SELF_RC=$?
            if [ "$SELF_RC" -eq 0 ]; then
                if [ -n "$SELF_OUT" ]; then
                    printf '%s\n' "$SELF_OUT" | while IFS= read -r line; do
                        if [ -n "$line" ]; then log "$line"; fi
                    done
                fi
                hash -r 2>/dev/null || true
                UV_VERSION=$(uv --version 2>/dev/null || echo "version unknown")
                log_ok "$UV_VERSION"
                write_summary OK "uv" "$UV_VERSION"
            else
                # Existing uv still works: warn rather than fatal
                write_warn "uv" "uv self update failed: $(error_reason "$SELF_OUT" "$SELF_RC")"
                write_summary OK "uv" "$UV_VERSION"
            fi
        elif [ -z "$BREW_PREFIX" ]; then
            write_warn "uv" "brew is on PATH but 'brew --prefix' returned empty -- keeping $uv_path ($UV_VERSION)"
            write_summary OK "uv" "$UV_VERSION"
        else
            write_warn "uv" "installed via a non-preferred method at $uv_path -- migrating to Homebrew"
            BREW_UV="$BREW_PREFIX/bin/uv"
            INSTALL_OUTPUT=""
            INSTALL_RC=0
            # A failed mktemp is checked on the next line: the install then streams uncaptured
            INSTALL_FILE=$(mktemp "${TMPDIR:-/tmp}/setup-uv.XXXXXX") || INSTALL_FILE=""
            if [ -x "$BREW_UV" ]; then
                log "Homebrew uv already exists at $BREW_UV -- upgrading via Homebrew..."
                INSTALL_OUTPUT=$(brew upgrade uv 2>&1) || INSTALL_RC=$?
                if [ "$INSTALL_RC" -ne 0 ] && printf '%s\n' "$INSTALL_OUTPUT" | grep -i 'already installed\|up.to.date\|No available upgrade' >/dev/null; then
                    INSTALL_RC=0
                fi
                if [ -n "$INSTALL_FILE" ]; then rm -f "$INSTALL_FILE"; fi
            else
                log "Installing uv via Homebrew (will remove shadowing binary after verification)..."
                if [ -n "$INSTALL_FILE" ]; then
                    brew install uv 2>&1 | tee "$INSTALL_FILE" | while IFS= read -r line; do log "$line"; done || INSTALL_RC=$?
                    INSTALL_OUTPUT=$(cat "$INSTALL_FILE")
                    rm -f "$INSTALL_FILE"
                else
                    log_detail "mktemp failed -- the brew install output is not captured; the reason falls back to its exit code"
                    brew install uv 2>&1 | while IFS= read -r line; do log "$line"; done || INSTALL_RC=$?
                fi
            fi

            # Verify Homebrew uv works BEFORE removing any shadowing binary (install-first cleanup)
            BREW_VER=""
            BREW_VER_RC=1
            if [ "$INSTALL_RC" -eq 0 ] && [ -x "$BREW_UV" ]; then
                # 2>/dev/null: verification probe; exit code and prefix checked immediately below
                BREW_VER=$("$BREW_UV" --version 2>/dev/null) && BREW_VER_RC=0 || BREW_VER_RC=$?
            fi

            if [ "$INSTALL_RC" -eq 0 ] && [ "$BREW_VER_RC" -eq 0 ] && [[ "$BREW_VER" == uv\ * ]]; then
                log_ok "Verified Homebrew uv ($BREW_VER at $BREW_UV)"
                # Remove shadowing user-local binary only when safely under user bin dirs
                case "$uv_path" in
                    "$HOME/.local/bin/"*|"$HOME/.cargo/bin/"*)
                        if [ "$uv_path" != "$BREW_UV" ]; then
                            if rm -f "$uv_path"; then
                                hash -r 2>/dev/null || true
                                log_ok "Removed shadowing $uv_path (Homebrew uv now active)"
                                uv_dir=$(dirname "$uv_path")
                                if [ -e "$uv_dir/uvx" ] && [ -x "$BREW_PREFIX/bin/uvx" ]; then
                                    if rm -f "$uv_dir/uvx"; then
                                        log_detail "Removed shadowing $uv_dir/uvx"
                                    else
                                        log_warn "Could not remove shadowing $uv_dir/uvx"
                                    fi
                                fi
                            else
                                write_action "uv" "Homebrew uv installed ($BREW_VER) but could not remove shadowing $uv_path" "Remove $uv_path so Homebrew uv wins on PATH"
                            fi
                        fi ;;
                    *)
                        write_action "uv" "Homebrew uv installed ($BREW_VER) but non-preferred $uv_path remains on PATH" "Remove $uv_path or place $BREW_PREFIX/bin earlier in PATH" ;;
                esac
                write_summary OK "uv" "$BREW_VER"
            else
                # The pre-existing uv still works -- keep it intact!
                if [ "$INSTALL_RC" -ne 0 ]; then
                    keep_reason="$(error_reason "$INSTALL_OUTPUT" "$INSTALL_RC")"
                elif [ ! -x "$BREW_UV" ]; then
                    keep_reason="brew exited 0 but $BREW_UV is not executable"
                else
                    keep_reason="Homebrew uv verification failed ($BREW_UV --version exited $BREW_VER_RC)"
                fi
                write_warn "uv" "brew migration failed, keeping $uv_path ($UV_VERSION): $keep_reason"
                write_summary OK "uv" "$UV_VERSION"
            fi
        fi
    fi
elif ! command -v brew >/dev/null 2>&1; then
    write_error "uv" "cannot install uv" "uv is not installed and Homebrew is not available"
else
    log "Installing uv via Homebrew..."
    # Streamed and teed, as above
    INSTALL_OUTPUT=""
    INSTALL_RC=0
    # A failed mktemp is checked on the next line: the install then streams uncaptured
    INSTALL_FILE=$(mktemp "${TMPDIR:-/tmp}/setup-uv.XXXXXX") || INSTALL_FILE=""
    if [ -n "$INSTALL_FILE" ]; then
        brew install uv 2>&1 | tee "$INSTALL_FILE" | while IFS= read -r line; do log "$line"; done || INSTALL_RC=$?
        INSTALL_OUTPUT=$(cat "$INSTALL_FILE")
        rm -f "$INSTALL_FILE"
    else
        log_detail "mktemp failed -- the brew install output is not captured; the error reason falls back to its exit code"
        brew install uv 2>&1 | while IFS= read -r line; do log "$line"; done || INSTALL_RC=$?
    fi
    if [ "$INSTALL_RC" -ne 0 ]; then
        write_error "uv" "brew install failed" "$(error_reason "$INSTALL_OUTPUT" "$INSTALL_RC")"
    fi
    if command -v uv >/dev/null 2>&1; then
        UV_VERSION=$(uv --version 2>/dev/null || echo "version unknown")
        log_ok "uv installed ($UV_VERSION)"
        write_summary OK "uv" "$UV_VERSION"
    elif [ "$INSTALL_RC" -ne 0 ]; then
        # One failure, one red line: the install error above is the cause
        log "uv not on PATH after the failed brew install"
    else
        write_error "uv" "installed but not on PATH" "command -v uv found nothing after brew install"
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
