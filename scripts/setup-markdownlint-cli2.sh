#!/usr/bin/env bash
# setup-markdownlint-cli2.sh -- Installs/upgrades markdownlint-cli2 globally on macOS and Linux.
# Safe to re-run -- upgrades on every run (no silent skip) via the Phase-2-approved
# channel per OS (never uses npx/bunx):
#   macOS: Homebrew (`brew install markdownlint-cli2` / `brew upgrade markdownlint-cli2`),
#          migrating non-preferred global npm installs safely (handling the
#          /opt/homebrew/bin symlink collision via `brew list --formula` + `readlink`).
#   Linux: Global npm (`npm install -g markdownlint-cli2@latest`), guarding Node.js >= 22.
#
# Platform: macOS and Linux (Windows lives in setup-markdownlint-cli2.ps1).
# Install source and platform status: the /tool-registry skill, entry "markdownlint-cli2"
# (official docs: https://github.com/DavidAnson/markdownlint-cli2, verified 2026-12-29).
#
# Usage: setup-markdownlint-cli2.sh [--dry-run] [--help]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_MDLINT_PLATFORM    macos|linux override for POSIX test suites covering
#                              both Homebrew (macos) and global-npm (linux) branches.

set -euo pipefail

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-markdownlint-cli2"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use setup-markdownlint-cli2.ps1."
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
        "Usage: setup-markdownlint-cli2.sh [--dry-run] [--help]" \
        "" \
        "Installs or upgrades markdownlint-cli2 globally on macOS (Homebrew) and Linux (npm)." \
        "Safe to re-run -- upgrades on every run; never uses npx/bunx." \
        "" \
        "Options:" \
        "  --dry-run    Preview actions without installing, upgrading, or uninstalling (same as AITOOLS_DRY_RUN=1)" \
        "  --help, -h   Show this help message and exit 0"
    exit 0
fi
if [ "${AITOOLS_DRY_RUN:-}" = "1" ]; then
    DRY_RUN=true
fi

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

# Extract bare semver X.Y.Z from `markdownlint-cli2 --help` (NEVER invoke --version:
# markdownlint-cli2 treats --version as a glob and exits 1; --help exits 2 by design).
# Accepts exit code 0 or 2; returns 0 with bare semver on stdout, or 1 on failure.
read_mdlint_version() { # [binary_path_or_name]
    local bin="${1:-markdownlint-cli2}" out="" rc=0 ver=""
    out=$("$bin" --help 2>&1) || rc=$?
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
        ver=$(printf '%s\n' "$out" | perl -ne 'next if $done; if (/^markdownlint-cli2 v(\d+\.\d+\.\d+)/) { print "$1\n"; $done = 1 }')
    fi
    if [ -n "$ver" ]; then
        printf '%s' "$ver"
        return 0
    fi
    write_output_detail "markdownlint-cli2 --help (exit $rc)" "$out"
    return 1
}

# True when $1 is a symlink pointing into Homebrew's Cellar for markdownlint-cli2.
is_brew_binary() { # bin_path
    local p="$1" target="" rc=0
    [ -n "$p" ] && [ -L "$p" ] || return 1
    # 2>/dev/null: readlink failure treated as non-brew; checked via rc
    target=$(readlink "$p" 2>/dev/null) || rc=$?
    [ "$rc" -eq 0 ] || return 1
    case "$target" in
        *Cellar/markdownlint-cli2/*|*Cellar/markdownlint-cli2) return 0 ;;
    esac
    return 1
}

# True when $1 belongs to a global npm install of markdownlint-cli2 (checks symlink
# target first, then npm global prefix + `npm list -g`, excluding Homebrew Cellar).
is_npm_binary() { # bin_path
    local p="$1" target="" rc=0 npm_pref="" npm_pref_rc=0 list_rc=0 list_out=""
    [ -n "$p" ] || return 1
    if is_brew_binary "$p"; then
        return 1
    fi
    if [ -L "$p" ]; then
        # 2>/dev/null: readlink failure handled via rc check below
        target=$(readlink "$p" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            case "$target" in
                *node_modules/markdownlint-cli2/*|*node_modules/markdownlint-cli2) return 0 ;;
            esac
        fi
    fi
    if command -v npm >/dev/null 2>&1; then
        # 2>/dev/null: npm prefix stderr ignored; checked via npm_pref_rc
        npm_pref=$(npm prefix -g 2>/dev/null) || npm_pref_rc=$?
        if [ "$npm_pref_rc" -eq 0 ] && [ -n "$npm_pref" ]; then
            if [ "$(canon_dir "$(dirname "$p")")" = "$(canon_dir "$npm_pref/bin")" ]; then
                list_out=$(npm list -g --depth=0 markdownlint-cli2 2>&1) || list_rc=$?
                if [ "$list_rc" -eq 0 ]; then
                    return 0
                fi
                write_output_detail "npm-list-check (exit $list_rc)" "$list_out"
            fi
        fi
    fi
    return 1
}

# Verify Homebrew-managed markdownlint-cli2 on PATH after install/upgrade/migration.
verify_mac_brew_result() { # action_verb ("installed" | "upgraded" | "uptodate" | "migrated"), brew_bin_dir, brew_bin_path, prev_ver
    local verb="$1" bdir="$2" bpath="$3" prev="$4"
    local resolved="" ver="" ver_rc=0
    hash -r
    # 2>/dev/null: command -v exits 1 when binary is not on PATH; checked via [ -n "$resolved" ]
    resolved=$(command -v markdownlint-cli2 2>/dev/null) || resolved=""
    if [ -z "$resolved" ]; then
        write_error "markdownlint-cli2" "installed but not on PATH" "command -v markdownlint-cli2 found nothing after Homebrew install"
        write_summary ACTION "" "Add ${bdir:-/opt/homebrew/bin} to PATH -- then restart your shell or AI harness"
        return 1
    fi
    if ! is_brew_binary "$resolved"; then
        write_error "markdownlint-cli2" "shadowed" "command -v markdownlint-cli2 resolves to $resolved instead of Homebrew (${bpath:-Cellar})"
        write_summary ACTION "" "Remove $resolved or place ${bdir:-/opt/homebrew/bin} ahead of it in PATH"
        return 1
    fi
    ver=$(read_mdlint_version "$resolved") || ver_rc=$?
    if [ "$ver_rc" -ne 0 ] || [ -z "$ver" ]; then
        write_error "markdownlint-cli2" "verification failed" "markdownlint-cli2 --help did not return a valid version"
        return 1
    fi
    case "$verb" in
        uptodate)
            log_ok "markdownlint-cli2 already up to date ($ver)" ;;
        upgraded)
            if [ -n "$prev" ] && [ "$prev" != "$ver" ]; then
                log_ok "Upgraded markdownlint-cli2 ($prev -> $ver)"
            else
                log_ok "markdownlint-cli2 $ver"
            fi ;;
        migrated)
            log_ok "Migrated to Homebrew: markdownlint-cli2 $ver" ;;
        *)
            log_ok "markdownlint-cli2 installed ($ver)" ;;
    esac
    log "Install path: $resolved"
    write_summary OK "markdownlint-cli2" "$(short_detail "$ver")"
    return 0
}

# --- Target platform ---
# Uses AITOOLS_PLATFORM from aitools-lib.sh; AITOOLS_MDLINT_PLATFORM allows POSIX
# test suites to exercise both macOS (Homebrew) and Linux (npm) branches on either host.
TARGET_PLATFORM="$AITOOLS_PLATFORM"
case "${AITOOLS_MDLINT_PLATFORM:-}" in
    macos|linux) TARGET_PLATFORM="$AITOOLS_MDLINT_PLATFORM" ;;
esac

if $DRY_RUN; then
    log "[DRY RUN] Preview mode -- nothing will be installed, upgraded, or uninstalled"
fi

case "$TARGET_PLATFORM" in
    macos)
        if ! command -v brew >/dev/null 2>&1; then
            if $DRY_RUN; then
                log "[DRY RUN] Would install markdownlint-cli2 via Homebrew (brew install markdownlint-cli2; brew not currently on PATH)"
                write_summary OK "markdownlint-cli2" "dry-run: would install"
            else
                write_error "markdownlint-cli2" "Homebrew not found" "brew is not on PATH -- install Homebrew first (aitools install Step 1)"
                write_summary ACTION "" "Install Homebrew (https://brew.sh) or run aitools install, then re-run"
            fi
        else
            brew_prefix=""
            brew_prefix_rc=0
            # 2>/dev/null: stderr ignored; empty prefix handled via [ -n "$brew_prefix" ]
            brew_prefix=$(brew --prefix 2>/dev/null) || brew_prefix_rc=$?
            if [ "$brew_prefix_rc" -ne 0 ]; then brew_prefix=""; fi
            brew_bin_dir=""
            brew_bin_path=""
            if [ -n "$brew_prefix" ]; then
                brew_bin_dir="$brew_prefix/bin"
                brew_bin_path="$brew_prefix/bin/markdownlint-cli2"
            fi

            brew_has_formula=false
            brew_list_rc=0
            brew_list_out=""
            brew_list_out=$(brew list --formula markdownlint-cli2 2>&1) || brew_list_rc=$?
            if [ "$brew_list_rc" -eq 0 ]; then
                brew_has_formula=true
            else
                write_output_detail "brew-list-check (exit $brew_list_rc)" "$brew_list_out"
            fi

            mdlint_path=""
            # 2>/dev/null: command -v exits 1 when binary is absent; checked via [ -n "$mdlint_path" ]
            mdlint_path=$(command -v markdownlint-cli2 2>/dev/null) || mdlint_path=""

            if $DRY_RUN; then
                if $brew_has_formula; then
                    cur_ver=""
                    if [ -n "$brew_bin_path" ] && is_brew_binary "$brew_bin_path" && [ -x "$brew_bin_path" ]; then
                        cur_ver=$(read_mdlint_version "$brew_bin_path") || cur_ver=""
                    elif [ -n "$mdlint_path" ] && is_brew_binary "$mdlint_path"; then
                        cur_ver=$(read_mdlint_version "$mdlint_path") || cur_ver=""
                    fi
                    log "[DRY RUN] Would run: brew upgrade markdownlint-cli2 (current: ${cur_ver:-unknown})"
                    write_summary OK "markdownlint-cli2" "dry-run: would upgrade"
                elif [ -n "$mdlint_path" ] && is_npm_binary "$mdlint_path"; then
                    log "[DRY RUN] Would migrate markdownlint-cli2 from npm ($mdlint_path) to Homebrew"
                    write_summary OK "markdownlint-cli2" "dry-run: would migrate"
                else
                    if [ -n "$mdlint_path" ]; then
                        log "[DRY RUN] Non-Homebrew binary at $mdlint_path; would run: brew install markdownlint-cli2"
                    else
                        log "[DRY RUN] Would run: brew install markdownlint-cli2"
                    fi
                    write_summary OK "markdownlint-cli2" "dry-run: would install"
                fi
            elif $brew_has_formula; then
                prev_ver=""
                if [ -n "$brew_bin_path" ] && is_brew_binary "$brew_bin_path" && [ -x "$brew_bin_path" ]; then
                    prev_ver=$(read_mdlint_version "$brew_bin_path") || prev_ver=""
                elif [ -n "$mdlint_path" ] && is_brew_binary "$mdlint_path"; then
                    prev_ver=$(read_mdlint_version "$mdlint_path") || prev_ver=""
                fi
                log "markdownlint-cli2 (${prev_ver:-unknown}) already installed via Homebrew -- checking for updates..."

                upg_rc=0
                upg_out=$(brew upgrade markdownlint-cli2 2>&1) || upg_rc=$?
                upg_uptodate=false
                upg_failed=false
                if printf '%s\n' "$upg_out" | grep -iE 'already installed|up.to.date|No available upgrade' >/dev/null && ! printf '%s\n' "$upg_out" | grep -iE '(^| )error:|fatal:' >/dev/null; then
                    upg_uptodate=true
                elif [ "$upg_rc" -ne 0 ]; then
                    upg_failed=true
                elif printf '%s\n' "$upg_out" | grep -iE '(^| )error:|fatal:' >/dev/null; then
                    upg_failed=true
                fi

                if $upg_failed; then
                    # Standard 3: existing working Homebrew CLI -> WARN + OK (exit 0)
                    cur_ver=""
                    if [ -n "$mdlint_path" ] && is_brew_binary "$mdlint_path"; then
                        cur_ver=$(read_mdlint_version "$mdlint_path") || cur_ver=""
                    elif [ -n "$brew_bin_path" ] && is_brew_binary "$brew_bin_path" && [ -x "$brew_bin_path" ]; then
                        cur_ver=$(read_mdlint_version "$brew_bin_path") || cur_ver=""
                    fi
                    if [ -n "$cur_ver" ]; then
                        if [ -n "$mdlint_path" ] && ! is_brew_binary "$mdlint_path"; then
                            write_warn "markdownlint-cli2" "brew upgrade failed: $(error_reason "$upg_out" "$upg_rc")"
                            write_error "markdownlint-cli2" "shadowed" "command -v markdownlint-cli2 resolves to $mdlint_path instead of Homebrew (${brew_bin_path:-Cellar})"
                            write_summary ACTION "" "Remove $mdlint_path or place ${brew_bin_dir:-/opt/homebrew/bin} ahead of it in PATH"
                        else
                            write_warn "markdownlint-cli2" "brew upgrade failed: $(error_reason "$upg_out" "$upg_rc")"
                            write_summary OK "markdownlint-cli2" "$(short_detail "$cur_ver")"
                        fi
                    else
                        write_error "markdownlint-cli2" "brew upgrade failed" "$(error_reason "$upg_out" "$upg_rc")"
                    fi
                else
                    if ! $upg_uptodate; then
                        write_output_detail "brew-upgrade-markdownlint-cli2" "$upg_out"
                    fi
                    cleanup_failed=false
                    migrated_npm=false
                    # If an npm copy was shadowing the Homebrew formula, clean it up safely.
                    if [ -n "$mdlint_path" ] && is_npm_binary "$mdlint_path"; then
                        is_colliding_shadow=false
                        if [ -n "$brew_bin_dir" ] && [ "$(canon_dir "$(dirname "$mdlint_path")")" = "$(canon_dir "$brew_bin_dir")" ]; then
                            is_colliding_shadow=true
                        fi

                        if $is_colliding_shadow; then
                            # Colliding npm symlink occupies <brew-prefix>/bin/markdownlint-cli2:
                            # uninstall npm first, then `brew link` the Cellar keg.
                            write_warn "markdownlint-cli2" "npm copy at $mdlint_path shadows Homebrew prefix -- uninstalling global npm copy and relinking Homebrew"
                            if ! command -v npm >/dev/null 2>&1; then
                                cleanup_failed=true
                                write_error "markdownlint-cli2" "cannot migrate colliding npm install" "npm not found on PATH to uninstall $mdlint_path"
                                write_summary ACTION "" "Remove $mdlint_path manually and run: brew link markdownlint-cli2"
                            else
                                uninst_rc=0
                                uninst_out=$(npm uninstall -g markdownlint-cli2 2>&1) || uninst_rc=$?
                                if [ "$uninst_rc" -ne 0 ]; then
                                    cleanup_failed=true
                                    write_error "markdownlint-cli2" "npm uninstall failed during migration" "$(error_reason "$uninst_out" "$uninst_rc")"
                                    write_summary ACTION "" "Uninstall global npm markdownlint-cli2 and run: brew link markdownlint-cli2"
                                else
                                    write_output_detail "npm-uninstall-markdownlint-cli2" "$uninst_out"
                                    hash -r
                                    link_rc=0
                                    link_out=$(brew link markdownlint-cli2 2>&1) || link_rc=$?
                                    if [ "$link_rc" -ne 0 ]; then
                                        cleanup_failed=true
                                        write_error "markdownlint-cli2" "brew link failed" "$(error_reason "$link_out" "$link_rc")"
                                        write_summary ACTION "" "Run: brew link --overwrite markdownlint-cli2 (or inspect ${brew_bin_path:-/opt/homebrew/bin/markdownlint-cli2})"
                                    else
                                        write_output_detail "brew-link-markdownlint-cli2" "$link_out"
                                        hash -r
                                        migrated_npm=true
                                    fi
                                fi
                            fi
                        else
                            # Non-colliding npm copy (e.g. ~/.npm-global/bin): verify Homebrew binary
                            # works (running `brew link` first if unlinked) BEFORE uninstalling npm copy.
                            brew_ready=false
                            if [ -n "$brew_bin_path" ] && is_brew_binary "$brew_bin_path" && [ -x "$brew_bin_path" ] && read_mdlint_version "$brew_bin_path" >/dev/null; then
                                brew_ready=true
                            else
                                link_rc=0
                                link_out=$(brew link markdownlint-cli2 2>&1) || link_rc=$?
                                if [ "$link_rc" -ne 0 ]; then
                                    cleanup_failed=true
                                    write_error "markdownlint-cli2" "brew link failed" "$(error_reason "$link_out" "$link_rc")"
                                    write_summary ACTION "" "Run: brew link markdownlint-cli2 (keeping existing npm copy at $mdlint_path)"
                                else
                                    write_output_detail "brew-link-markdownlint-cli2" "$link_out"
                                    hash -r
                                    if [ -n "$brew_bin_path" ] && is_brew_binary "$brew_bin_path" && [ -x "$brew_bin_path" ] && read_mdlint_version "$brew_bin_path" >/dev/null; then
                                        brew_ready=true
                                    else
                                        cleanup_failed=true
                                        write_error "markdownlint-cli2" "verification failed after brew link" "Homebrew binary ${brew_bin_path:-unknown} did not respond to --help; keeping existing npm copy"
                                    fi
                                fi
                            fi

                            if $brew_ready; then
                                write_warn "markdownlint-cli2" "npm copy at $mdlint_path shadows Homebrew -- uninstalling global npm copy"
                                if command -v npm >/dev/null 2>&1; then
                                    uninst_rc=0
                                    uninst_out=$(npm uninstall -g markdownlint-cli2 2>&1) || uninst_rc=$?
                                    if [ "$uninst_rc" -ne 0 ]; then
                                        write_warn "markdownlint-cli2" "npm uninstall -g markdownlint-cli2 failed: $(error_reason "$uninst_out" "$uninst_rc")"
                                    else
                                        write_output_detail "npm-uninstall-markdownlint-cli2" "$uninst_out"
                                        migrated_npm=true
                                    fi
                                else
                                    write_warn "markdownlint-cli2" "npm not found on PATH to uninstall old copy at $mdlint_path"
                                fi
                                hash -r
                            fi
                        fi
                    fi

                    if ! $cleanup_failed; then
                        if $migrated_npm; then
                            verify_mac_brew_result "migrated" "$brew_bin_dir" "$brew_bin_path" "$prev_ver" || true # errors already recorded via write_error
                        elif $upg_uptodate; then
                            verify_mac_brew_result "uptodate" "$brew_bin_dir" "$brew_bin_path" "$prev_ver" || true # errors already recorded via write_error
                        else
                            verify_mac_brew_result "upgraded" "$brew_bin_dir" "$brew_bin_path" "$prev_ver" || true # errors already recorded via write_error
                        fi
                    fi
                fi
            elif [ -n "$mdlint_path" ] && is_npm_binary "$mdlint_path"; then
                is_colliding=false
                if [ -n "$brew_bin_dir" ] && [ "$(canon_dir "$(dirname "$mdlint_path")")" = "$(canon_dir "$brew_bin_dir")" ]; then
                    is_colliding=true
                fi

                if $is_colliding; then
                    # Colliding npm copy at <brew-prefix>/bin/markdownlint-cli2:
                    # must uninstall npm first or `brew link` will collide.
                    write_warn "markdownlint-cli2" "installed via npm at $mdlint_path (collides with Homebrew prefix) -- migrating to Homebrew"
                    if ! command -v npm >/dev/null 2>&1; then
                        write_error "markdownlint-cli2" "cannot migrate colliding npm install" "npm not found on PATH to uninstall $mdlint_path"
                        write_summary ACTION "" "Remove $mdlint_path manually and run: brew install markdownlint-cli2"
                    else
                        uninst_rc=0
                        uninst_out=$(npm uninstall -g markdownlint-cli2 2>&1) || uninst_rc=$?
                        if [ "$uninst_rc" -ne 0 ]; then
                            write_error "markdownlint-cli2" "npm uninstall failed during migration" "$(error_reason "$uninst_out" "$uninst_rc")"
                            write_summary ACTION "" "Uninstall global npm markdownlint-cli2 and run: brew install markdownlint-cli2"
                        else
                            write_output_detail "npm-uninstall-markdownlint-cli2" "$uninst_out"
                            hash -r
                            log "Installing markdownlint-cli2 via Homebrew..."
                            inst_rc=0
                            inst_out=$(brew install markdownlint-cli2 2>&1) || inst_rc=$?
                            if [ "$inst_rc" -ne 0 ]; then
                                write_error "markdownlint-cli2" "brew install failed" "$(error_reason "$inst_out" "$inst_rc")"
                            else
                                write_output_detail "brew-install-markdownlint-cli2" "$inst_out"
                                verify_mac_brew_result "migrated" "$brew_bin_dir" "$brew_bin_path" "" || true # errors already recorded via write_error
                            fi
                        fi
                    fi
                else
                    # Non-colliding npm copy (e.g. ~/.npm-global/bin): install-first!
                    # Install Homebrew and verify its binary BEFORE removing the npm copy.
                    write_warn "markdownlint-cli2" "installed via npm at $mdlint_path -- migrating to Homebrew"
                    log "Installing markdownlint-cli2 via Homebrew (install-first migration)..."
                    inst_rc=0
                    inst_out=$(brew install markdownlint-cli2 2>&1) || inst_rc=$?
                    if [ "$inst_rc" -ne 0 ]; then
                        write_error "markdownlint-cli2" "brew install failed" "$(error_reason "$inst_out" "$inst_rc")"
                    else
                        write_output_detail "brew-install-markdownlint-cli2" "$inst_out"
                        brew_ok=false
                        if [ -n "$brew_bin_path" ] && is_brew_binary "$brew_bin_path" && [ -x "$brew_bin_path" ] && read_mdlint_version "$brew_bin_path" >/dev/null; then
                            brew_ok=true
                        fi
                        if ! $brew_ok; then
                            write_error "markdownlint-cli2" "verification failed after brew install" "Homebrew binary ${brew_bin_path:-unknown} did not respond to --help; keeping existing npm copy"
                        else
                            if command -v npm >/dev/null 2>&1; then
                                uninst_rc=0
                                uninst_out=$(npm uninstall -g markdownlint-cli2 2>&1) || uninst_rc=$?
                                if [ "$uninst_rc" -ne 0 ]; then
                                    write_warn "markdownlint-cli2" "npm uninstall -g markdownlint-cli2 failed: $(error_reason "$uninst_out" "$uninst_rc")"
                                else
                                    write_output_detail "npm-uninstall-markdownlint-cli2" "$uninst_out"
                                fi
                            else
                                write_warn "markdownlint-cli2" "npm not found on PATH to uninstall old copy at $mdlint_path"
                            fi
                            verify_mac_brew_result "migrated" "$brew_bin_dir" "$brew_bin_path" "" || true # errors already recorded via write_error
                        fi
                    fi
                fi
            else
                # Fresh install, or unknown-source binary present (never delete unknown binaries)
                if [ -n "$mdlint_path" ]; then
                    log "Found non-Homebrew markdownlint-cli2 at $mdlint_path (unknown source -- will not delete)"
                fi
                log "Installing markdownlint-cli2 via Homebrew..."
                inst_rc=0
                inst_out=$(brew install markdownlint-cli2 2>&1) || inst_rc=$?
                if [ "$inst_rc" -ne 0 ]; then
                    write_error "markdownlint-cli2" "brew install failed" "$(error_reason "$inst_out" "$inst_rc")"
                else
                    write_output_detail "brew-install-markdownlint-cli2" "$inst_out"
                    verify_mac_brew_result "installed" "$brew_bin_dir" "$brew_bin_path" "" || true # errors already recorded via write_error
                fi
            fi
        fi
        ;;

    *)
        # Linux: global npm (`npm install -g markdownlint-cli2@latest`)
        existing_path=""
        # 2>/dev/null: command -v exits 1 when binary is absent; checked via [ -n "$existing_path" ]
        existing_path=$(command -v markdownlint-cli2 2>/dev/null) || existing_path=""

        if $DRY_RUN; then
            if [ -n "$existing_path" ]; then
                cur_ver=""
                cur_ver=$(read_mdlint_version "$existing_path") || cur_ver=""
                log "[DRY RUN] Would run: npm install -g markdownlint-cli2@latest (current: ${cur_ver:-unknown})"
                write_summary OK "markdownlint-cli2" "dry-run: would upgrade"
            else
                log "[DRY RUN] Would run: npm install -g markdownlint-cli2@latest"
                write_summary OK "markdownlint-cli2" "dry-run: would install"
            fi
        else
            prereqs_ok=true
            if ! command -v node >/dev/null 2>&1; then
                prereqs_ok=false
                write_error "markdownlint-cli2" "Node.js not found" "node is not on PATH -- Node.js >= 22 is required (aitools install Step 6)"
                write_summary ACTION "" "Install Node.js >= 22 and re-run aitools install"
            else
                node_ver_rc=0
                node_ver_out=$(node --version 2>&1) || node_ver_rc=$?
                node_major=""
                if [ "$node_ver_rc" -eq 0 ]; then
                    node_major=$(printf '%s\n' "$node_ver_out" | perl -ne 'next if $done; if (/v?(\d+)\.\d+\.\d+/) { print "$1\n"; $done = 1 }')
                fi
                if [ "$node_ver_rc" -ne 0 ] || [ -z "$node_major" ]; then
                    prereqs_ok=false
                    write_error "markdownlint-cli2" "Node.js version check failed" "$(error_reason "$node_ver_out" "$node_ver_rc")"
                elif [ "$node_major" -lt 22 ]; then
                    prereqs_ok=false
                    node_ver_clean=$(printf '%s' "$node_ver_out" | tr -d '\r\n')
                    write_error "markdownlint-cli2" "Node.js >= 22 required" "found Node.js $node_ver_clean (markdownlint-cli2 requires Node.js >= 22)"
                    write_summary ACTION "" "Upgrade Node.js to >= 22 and re-run aitools install"
                fi
            fi

            if $prereqs_ok && ! command -v npm >/dev/null 2>&1; then
                prereqs_ok=false
                write_error "markdownlint-cli2" "npm not found" "npm is not on PATH -- install Node.js >= 22 with npm first"
                write_summary ACTION "" "Ensure npm is installed with Node.js >= 22 and re-run"
            fi

            if $prereqs_ok; then
                had_existing=false
                prev_ver=""
                if [ -n "$existing_path" ]; then
                    prev_ver=$(read_mdlint_version "$existing_path") || prev_ver=""
                    if [ -n "$prev_ver" ]; then
                        had_existing=true
                        log "Found existing markdownlint-cli2 $prev_ver at $existing_path -- upgrading to latest..."
                    else
                        log "Found existing markdownlint-cli2 at $existing_path (version unreadable) -- reinstalling..."
                    fi
                else
                    log "Installing markdownlint-cli2 via global npm..."
                fi

                npm_rc=0
                npm_out=$(npm install -g markdownlint-cli2@latest 2>&1) || npm_rc=$?
                hash -r

                if [ "$npm_rc" -ne 0 ]; then
                    is_eacces=false
                    if printf '%s\n' "$npm_out" | grep -iE 'EACCES|permission denied' >/dev/null; then
                        is_eacces=true
                        log "Hint: configure a user-writable npm prefix (never use sudo): npm config set prefix ~/.npm-global and add ~/.npm-global/bin to PATH"
                    fi

                    if $had_existing; then
                        npm_prefix=""
                        npm_prefix_rc=0
                        # 2>/dev/null: npm prefix stderr ignored; checked via npm_prefix_rc
                        npm_prefix=$(npm prefix -g 2>/dev/null) || npm_prefix_rc=$?
                        if [ "$npm_prefix_rc" -ne 0 ]; then npm_prefix=""; fi

                        existing_in_npm_prefix=false
                        if [ -n "$npm_prefix" ] && [ "$(canon_dir "$(dirname "$existing_path")")" = "$(canon_dir "$npm_prefix/bin")" ]; then
                            existing_in_npm_prefix=true
                        fi

                        if $existing_in_npm_prefix; then
                            still_ver=""
                            still_ver=$(read_mdlint_version "$existing_path") || still_ver=""
                            if [ -n "$still_ver" ]; then
                                # Standard 3: existing preferred npm-global CLI still works -> WARN + OK (exit 0)
                                write_warn "markdownlint-cli2" "npm upgrade failed (exit $npm_rc): $(error_reason "$npm_out" "$npm_rc")"
                                if $is_eacces; then
                                    write_summary ACTION "" "Configure a user-writable npm prefix (npm config set prefix ~/.npm-global) and add ~/.npm-global/bin to PATH"
                                fi
                                write_summary OK "markdownlint-cli2" "$(short_detail "$still_ver")"
                            else
                                write_error "markdownlint-cli2" "npm upgrade failed" "$(error_reason "$npm_out" "$npm_rc")"
                                if $is_eacces; then
                                    write_summary ACTION "" "Configure a user-writable npm prefix (npm config set prefix ~/.npm-global) and add ~/.npm-global/bin to PATH"
                                fi
                            fi
                        else
                            prefix_desc="unknown"
                            if [ -n "$npm_prefix" ]; then prefix_desc="$npm_prefix/bin"; fi
                            write_error "markdownlint-cli2" "npm install failed" "$(error_reason "$npm_out" "$npm_rc") (existing binary at $existing_path is outside global npm prefix $prefix_desc)"
                            if $is_eacces; then
                                write_summary ACTION "" "Configure a user-writable npm prefix (npm config set prefix ~/.npm-global) and add ~/.npm-global/bin to PATH"
                            fi
                            if [ -n "$npm_prefix" ]; then
                                write_summary ACTION "" "Remove $existing_path or place $npm_prefix/bin ahead of it in PATH, then re-run"
                            else
                                write_summary ACTION "" "Resolve npm install failure and verify global npm bin is ahead of $existing_path in PATH"
                            fi
                        fi
                    else
                        write_error "markdownlint-cli2" "npm install failed" "$(error_reason "$npm_out" "$npm_rc")"
                        if $is_eacces; then
                            write_summary ACTION "" "Configure a user-writable npm prefix (npm config set prefix ~/.npm-global) and add ~/.npm-global/bin to PATH"
                        fi
                    fi
                else
                    write_output_detail "npm-install-markdownlint-cli2" "$npm_out"

                    npm_prefix=""
                    npm_prefix_rc=0
                    # 2>/dev/null: npm prefix stderr ignored; checked via npm_prefix_rc
                    npm_prefix=$(npm prefix -g 2>/dev/null) || npm_prefix_rc=$?
                    if [ "$npm_prefix_rc" -ne 0 ]; then npm_prefix=""; fi

                    resolved_path=""
                    # 2>/dev/null: command -v exits 1 when not on PATH; checked via [ -n "$resolved_path" ]
                    resolved_path=$(command -v markdownlint-cli2 2>/dev/null) || resolved_path=""

                    if [ -z "$resolved_path" ]; then
                        hint_dir="${npm_prefix:+$npm_prefix/bin}"
                        write_error "markdownlint-cli2" "installed but not on PATH" "command -v markdownlint-cli2 found nothing after npm install -g"
                        write_summary ACTION "" "Add ${hint_dir:-your global npm bin directory} to PATH -- then restart your shell or AI harness"
                    elif [ -n "$npm_prefix" ] && [ -x "$npm_prefix/bin/markdownlint-cli2" ] && [ "$(canon_dir "$(dirname "$resolved_path")")" != "$(canon_dir "$npm_prefix/bin")" ]; then
                        write_error "markdownlint-cli2" "shadowed" "command -v markdownlint-cli2 resolves to $resolved_path instead of npm global bin ($npm_prefix/bin/markdownlint-cli2)"
                        write_summary ACTION "" "Remove $resolved_path or place $npm_prefix/bin ahead of it in PATH"
                    else
                        new_ver=""
                        new_ver_rc=0
                        new_ver=$(read_mdlint_version "$resolved_path") || new_ver_rc=$?
                        if [ "$new_ver_rc" -ne 0 ] || [ -z "$new_ver" ]; then
                            write_error "markdownlint-cli2" "verification failed after install" "markdownlint-cli2 --help did not return a valid version"
                        else
                            if $had_existing; then
                                if [ "$prev_ver" = "$new_ver" ]; then
                                    log_ok "markdownlint-cli2 already up to date ($new_ver)"
                                else
                                    log_ok "Upgraded markdownlint-cli2 ($prev_ver -> $new_ver)"
                                fi
                            else
                                log_ok "markdownlint-cli2 installed ($new_ver)"
                            fi
                            log "Install path: $resolved_path"
                            write_summary OK "markdownlint-cli2" "$(short_detail "$new_ver")"
                        fi
                    fi
                fi
            fi
        fi
        ;;
esac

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
