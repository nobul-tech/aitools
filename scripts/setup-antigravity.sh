#!/usr/bin/env bash
# setup-antigravity.sh -- Installs/updates Google Antigravity (CLI, Agents UI, IDE) on macOS/Linux.
# Safe to re-run -- detects existing installs and upgrades or verifies as needed.
#
# Three surfaces (distinct distributions, shared OAuth auth layer):
#   1. antigravity cli  (agy): native install.sh on macOS, Linux, and cloud environments;
#                       updates via `agy update`; checks auth via `agy login --status`.
#   2. antigravity      (Agents UI / App 2.0): Homebrew cask `antigravity` on macOS
#                       (detects pre-existing /Applications/Antigravity.app DMG installs
#                       first; vendor auto-updates); n/a in cloud/headless Linux;
#                       ACTION (evaluating) on local Linux Desktop.
#   3. antigravity ide  (standalone IDE): Homebrew cask `antigravity-ide` on macOS
#                       (detects pre-existing /Applications/Antigravity IDE.app first;
#                       reads Info.plist CFBundleShortVersionString -- NOT `antigravity-ide
#                       --version`, which prints VS Code base 1.107.0); n/a in cloud/headless
#                       Linux; ACTION (evaluating) on local Linux Desktop.
#
# Usage: setup-antigravity.sh [--dry-run]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_AGY_APP_DIR         macOS app bundle directory (default: /Applications)
#   AITOOLS_AGY_INSTALL_URL     CLI install script URL (default: https://antigravity.google/cli/install.sh)
#   AITOOLS_AGY_LEGACY_BIN_DIR  Legacy 1.x bin dir to check for dangling symlinks
#                               (default: $HOME/.antigravity/antigravity/bin)
#
# See the /tool-registry skill and reference/evaluations/antigravity-multiplatform-2026-12-10.md.

set -euo pipefail

# --- Arguments ---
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
logging_init "setup-antigravity"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use setup-antigravity.ps1."
        exit 1 ;;
esac

if $DRY_RUN; then
    log "[DRY RUN] Preview mode -- nothing will be installed or upgraded"
fi

AGY_INSTALL_URL="${AITOOLS_AGY_INSTALL_URL:-https://antigravity.google/cli/install.sh}"
AGY_APP_DIR="${AITOOLS_AGY_APP_DIR:-/Applications}"
AGY_LEGACY_BIN_DIR="${AITOOLS_AGY_LEGACY_BIN_DIR:-$HOME/.antigravity/antigravity/bin}"
AGY_LINUX_DOWNLOAD_URL="https://antigravity.google/download/?os=linux"

# Keep OK status text at or under 30 chars (script-standards.md).
short_detail() {
    local text="$1"
    if [ "${#text}" -gt 30 ]; then
        printf '%s...' "${text:0:27}"
    else
        printf '%s' "$text"
    fi
}

# Read macOS bundle CFBundleShortVersionString via PlistBuddy (fallback: "installed").
read_app_version() {
    local plist="$1" ver=""
    if [ -f "$plist" ] && [ -x /usr/libexec/PlistBuddy ]; then
        # 2>/dev/null: PlistBuddy prints to stderr when a key is missing; fallback handles empty output
        ver=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist" 2>/dev/null | sed -n '1p') || ver=""
    fi
    if [ -n "$ver" ]; then
        printf '%s' "$ver"
    else
        printf 'installed'
    fi
}

# ============================================================
# 1. Antigravity CLI (agy) -- all platforms and environments
# ============================================================
log "Antigravity CLI (agy)"

# Check for legacy 1.x dangling symlinks (~/.antigravity/antigravity/bin/{agy,antigravity}).
for legacy_name in agy antigravity; do
    legacy_link="$AGY_LEGACY_BIN_DIR/$legacy_name"
    if [ -L "$legacy_link" ] && [ ! -e "$legacy_link" ]; then
        write_warn "antigravity cli" "dangling legacy 1.x symlink at $(display_path "$legacy_link") -- remove it to avoid PATH confusion"
    fi
done

agy_bin=""
agy_on_path=false
# 2>/dev/null: command -v returns 1 when agy is not on PATH; handled by the if/elif below
if agy_bin=$(command -v agy 2>/dev/null); then
    agy_on_path=true
elif [ -x "$HOME/.local/bin/agy" ]; then
    agy_bin="$HOME/.local/bin/agy"
fi

if [ -n "$agy_bin" ]; then
    # 2>/dev/null: version probe may write stderr warnings; fallback handles empty output
    agy_ver=$("$agy_bin" --version 2>/dev/null | sed -n '1p') || agy_ver=""
    log_ok "Antigravity CLI already installed (${agy_ver:-unknown})"
    log "Install path: $agy_bin"

    # Warn if macOS agy is served by Homebrew cask wrapper (which disables auto-update).
    if $IS_MACOS; then
        case "$agy_bin" in
            /opt/homebrew/*|/usr/local/Caskroom/*|/usr/local/bin/agy)
                brew_cask_detected=false
                # 2>/dev/null: grep may fail on unreadable or binary files; handled by if/else
                if grep -F "AGY_CLI_DISABLE_AUTO_UPDATE" "$agy_bin" >/dev/null 2>&1; then
                    brew_cask_detected=true
                elif [ -L "$agy_bin" ]; then
                    # 2>/dev/null: readlink errors if symlink disappeared; handled by case below
                    link_target=$(readlink "$agy_bin" 2>/dev/null) || link_target=""
                    case "$link_target" in
                        *Caskroom/antigravity-cli*) brew_cask_detected=true ;;
                    esac
                fi
                if $brew_cask_detected; then
                    write_warn "antigravity cli" "installed via Homebrew cask (disables native auto-update) -- prefer native installer"
                fi ;;
        esac
    fi

    if ! $agy_on_path; then
        write_error "antigravity cli" "installed but not on PATH" "add ~/.local/bin to PATH and restart your shell"
        write_summary ACTION "" "Add ~/.local/bin to PATH and restart your shell"
    elif $DRY_RUN; then
        log "[DRY RUN] Would run: agy update"
        write_summary OK "antigravity cli" "$(short_detail "dry-run: ${agy_ver:-installed}")"
    else
        log "Running agy update..."
        update_rc=0
        update_out=$("$agy_bin" update 2>&1) || update_rc=$?
        if [ "$update_rc" -ne 0 ]; then
            # Installed binary still works: Standard 3 WARN + OK
            write_warn "antigravity cli" "agy update failed (exit $update_rc): $(error_reason "$update_out" "$update_rc")"
        else
            while IFS= read -r line; do
                if [ -n "$line" ]; then log "$line"; fi
            done <<< "$update_out"
            log_ok "agy update finished"
        fi
        # Re-read version after update; 2>/dev/null stderr ignored, fallback keeps prior value
        new_ver=$("$agy_bin" --version 2>/dev/null | sed -n '1p') || new_ver=""
        if [ -n "$new_ver" ]; then agy_ver="$new_ver"; fi
        write_summary OK "antigravity cli" "$(short_detail "${agy_ver:-installed}")"
    fi
else
    if $DRY_RUN; then
        log "[DRY RUN] Would run: curl -fsSL $AGY_INSTALL_URL | bash"
        write_summary OK "antigravity cli" "dry-run: would install"
    else
        log "Installing Antigravity CLI via official native installer..."
        agy_rc=0
        agy_dl=""
        agy_tmp=""
        if ! agy_dl=$(mktemp 2>&1); then
            write_error "antigravity cli" "Antigravity CLI install failed" "mktemp failed for installer download: $agy_dl"
            agy_rc=1
            agy_dl=""
        else
            if ! agy_tmp=$(mktemp 2>&1); then
                log_detail "setup-antigravity: no temp file for install output ($agy_tmp) -- failure reason will be exit code"
                agy_tmp="/dev/null"
            fi
            # Download installer completely before executing so curl stderr is captured and
            # partial downloads are never executed.
            curl_rc=0
            curl -fsSL "$AGY_INSTALL_URL" -o "$agy_dl" 2>"$agy_tmp" || curl_rc=$?
            if [ "$curl_rc" -ne 0 ]; then
                curl_out=""
                if [ "$agy_tmp" != "/dev/null" ]; then
                    # 2>/dev/null: fallback to empty string if temp file unreadable; curl_rc tracks failure
                    curl_out=$(cat "$agy_tmp" 2>/dev/null) || curl_out=""
                fi
                agy_rc="$curl_rc"
                write_error "antigravity cli" "Antigravity CLI download failed (exit $curl_rc)" "$(error_reason "$curl_out" "$curl_rc")"
            else
                if bash "$agy_dl" 2>&1 | tee "$agy_tmp" | while IFS= read -r line; do log "$line"; done; then
                    agy_rc=0
                else
                    agy_ps=("${PIPESTATUS[@]}")
                    agy_rc=${agy_ps[0]}
                fi
                agy_out=""
                if [ "$agy_tmp" != "/dev/null" ]; then
                    # 2>/dev/null: fallback to empty string if temp file unreadable; agy_rc tracks failure
                    agy_out=$(cat "$agy_tmp" 2>/dev/null) || agy_out=""
                fi
                if [ "$agy_rc" -ne 0 ]; then
                    write_error "antigravity cli" "Antigravity CLI install script failed (exit $agy_rc)" "$(error_reason "$agy_out" "$agy_rc")"
                fi
            fi
            if [ -n "$agy_dl" ] && ! rm -f "$agy_dl"; then log_detail "setup-antigravity: could not remove $agy_dl"; fi
            if [ -n "$agy_tmp" ] && [ "$agy_tmp" != "/dev/null" ] && ! rm -f "$agy_tmp"; then log_detail "setup-antigravity: could not remove $agy_tmp"; fi
        fi

        # Verify installation
        # 2>/dev/null: command -v returns 1 when not on PATH; handled by the if/elif/else below
        if agy_bin=$(command -v agy 2>/dev/null); then
            agy_on_path=true
            # 2>/dev/null: version probe stderr ignored; fallback handles empty output
            agy_ver=$("$agy_bin" --version 2>/dev/null | sed -n '1p') || agy_ver=""
            log_ok "Antigravity CLI installed (${agy_ver:-unknown})"
            log "Install path: $agy_bin"
            write_summary OK "antigravity cli" "$(short_detail "${agy_ver:-installed}")"
        elif [ -x "$HOME/.local/bin/agy" ]; then
            agy_bin="$HOME/.local/bin/agy"
            # 2>/dev/null: version probe stderr ignored; fallback handles empty output
            agy_ver=$("$agy_bin" --version 2>/dev/null | sed -n '1p') || agy_ver=""
            log_ok "Antigravity CLI installed at $(display_path "$agy_bin") (${agy_ver:-unknown})"
            write_error "antigravity cli" "installed but not on PATH" "add ~/.local/bin to PATH and restart your shell"
            write_summary ACTION "" "Add ~/.local/bin to PATH and restart your shell"
        elif [ "$agy_rc" -ne 0 ]; then
            log "agy not found in PATH after the failed install"
        else
            write_error "antigravity cli" "installed but not on PATH" "restart the terminal and re-run"
        fi
    fi
fi

# Read-only auth status check (only when agy is on PATH and not dry-run)
if $agy_on_path && [ -n "$agy_bin" ] && ! $DRY_RUN; then
    auth_rc=0
    auth_out=$("$agy_bin" login --status 2>&1) || auth_rc=$?
    if [ "$auth_rc" -eq 0 ]; then
        auth_line=$(printf '%s\n' "$auth_out" | sed -n '1p')
        log_ok "Antigravity auth: ${auth_line:-authenticated}"
    elif [ "${AGY_ADC_AUTH:-}" = "true" ]; then
        log_ok "Antigravity auth: AGY_ADC_AUTH=true set (ADC mode)"
    elif ! is_local_environment || { $IS_LINUX && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; }; then
        write_action "antigravity cli" "not authenticated -- run: agy login --no-browser (agy login --status exit $auth_rc)" \
            "Run: agy login --no-browser (or configure GEMINI_API_KEY / AGY_ADC_AUTH=true)"
    else
        write_action "antigravity cli" "not authenticated -- run: agy login (agy login --status exit $auth_rc)" \
            "Run: agy login"
    fi
fi

# ============================================================
# Helper: macOS / Linux GUI app installer (Antigravity App & IDE)
# ============================================================
install_gui_surface() {
    local tool_name="$1" display_name="$2" app_bundle="$3" cask_name="$4"
    log "$display_name"

    # Cloud environments (claude-code-web, etc.): GUI apps do not apply.
    if ! is_local_environment; then
        write_environment_skip "$tool_name" "desktop GUI app not applicable in $AITOOLS_ENVIRONMENT"
        return 0
    fi

    if $IS_MACOS; then
        local app_path="$AGY_APP_DIR/$app_bundle"
        local plist_path="$app_path/Contents/Info.plist"

        # Check pre-existing .app BEFORE brew install --cask (direct DMG installs live
        # in /Applications and cause `brew install --cask` to fail if not detected first).
        if [ -d "$app_path" ]; then
            local app_ver
            app_ver=$(read_app_version "$plist_path")
            log_ok "$display_name already installed ($app_ver)"
            log "App path: $app_path (auto-updates natively)"
            if $DRY_RUN; then
                write_summary OK "$tool_name" "$(short_detail "dry-run: $app_ver")"
            else
                write_summary OK "$tool_name" "$(short_detail "$app_ver")"
            fi
            return 0
        fi

        if $DRY_RUN; then
            log "[DRY RUN] Would run: brew install --cask $cask_name"
            write_summary OK "$tool_name" "dry-run: would install"
            return 0
        fi

        # 2>/dev/null: command -v returns 1 when brew is absent; handled by if/else below
        if ! command -v brew >/dev/null 2>&1; then
            write_action "$tool_name" "Homebrew not found -- cannot install $display_name automatically" \
                "Install Homebrew or download $display_name from https://antigravity.google/download"
            return 0
        fi

        log "Installing $display_name via Homebrew cask ($cask_name)..."
        local brew_rc=0 brew_out=""
        brew_out=$(brew install --cask "$cask_name" 2>&1) || brew_rc=$?
        if [ "$brew_rc" -ne 0 ]; then
            write_error "$tool_name" "brew install --cask $cask_name failed" "$(error_reason "$brew_out" "$brew_rc")"
            return 0
        fi
        while IFS= read -r line; do
            if [ -n "$line" ]; then log_detail "$line"; fi
        done <<< "$brew_out"

        if [ -d "$app_path" ]; then
            local app_ver
            app_ver=$(read_app_version "$plist_path")
            log_ok "$display_name installed ($app_ver)"
            log "App path: $app_path"
            write_summary OK "$tool_name" "$(short_detail "$app_ver")"
        else
            write_error "$tool_name" "installed but app bundle not found" "$app_path missing after brew install --cask $cask_name"
        fi
        return 0
    fi

    if $IS_LINUX; then
        # Headless Linux (servers, cursor-cloud, containers without X11/Wayland): n/a.
        if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
            log "n/a on headless Linux: $display_name requires a graphical display"
            write_summary OK "$tool_name" "n/a (headless)"
            return 0
        fi

        # Local Linux Desktop (evaluating -- legacy v1.x APT repo is deprecated/frozen).
        # # UNVERIFIED: Ubuntu Desktop .tar.gz vs .deb install paths not yet trialed.
        write_action "$tool_name" "Linux Desktop install is manual (evaluating; legacy APT repo is deprecated)" \
            "Download $display_name for Linux from $AGY_LINUX_DOWNLOAD_URL"
        return 0
    fi

    log "n/a on $AITOOLS_PLATFORM: $display_name is not supported on this platform"
    write_summary OK "$tool_name" "$(short_detail "n/a ($AITOOLS_PLATFORM)")"
    return 0
}

# ============================================================
# 2. Antigravity App / Agents UI (2.0)
# ============================================================
install_gui_surface "antigravity" "Antigravity (Agents UI)" "Antigravity.app" "antigravity"

# ============================================================
# 3. Antigravity IDE (standalone)
# ============================================================
install_gui_surface "antigravity ide" "Antigravity IDE" "Antigravity IDE.app" "antigravity-ide"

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
