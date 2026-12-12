#!/usr/bin/env bash
# setup-python.sh -- Manages Python via uv (unified manager, macOS/Linux)
# Safe to re-run -- idempotent; upgrades installed patches and detects newer
# stable CPython minor/major releases at runtime.
#
# uv is the single source of truth for Python on macOS, Linux, and Windows.
# Behavior on rerun:
#   - Fresh machine (0 uv-managed CPython installed): installs latest stable
#     CPython minor as default (`python`/`python3` shims in ~/.local/bin).
#   - Already on latest stable minor: runs `uv python upgrade` (patch-upgrades
#     all installed managed minors, zero prompt).
#   - Newer stable minor/major available:
#       * --dry-run / AITOOLS_DRY_RUN=1: logs planned action, changes nothing.
#       * --force / AITOOLS_FORCE=1 or non-interactive: installs latest stable
#         alongside existing minor and sets latest as default (keeps old minor).
#       * Interactive TTY: prompts via read_menu_choice:
#           [u]pgrade : install latest --default --upgrade, verify python3
#                       resolves to latest uv shim, then uninstall old default
#           [i]nstall : install latest alongside + prompt [y/n] for default
#           [s]kip    : stay on current minor (patch-upgrade via uv python
#                       upgrade; asked again next interactive run)
#           [x]abort  : stop this script (exit 2)
#
# Requires uv -- setup-uv.sh MUST run before this script.
#
# See the /tool-registry skill for install source details.
# Usage: setup-python.sh [--dry-run] [--force]

set -euo pipefail

# --- Arguments & env passthrough ---
DRY_RUN=false
FORCE_RUN=false
for _arg in "$@"; do
    case "$_arg" in
        --dry-run) DRY_RUN=true ;;
        --force)   FORCE_RUN=true ;;
    esac
done
if [ "${AITOOLS_DRY_RUN:-0}" = "1" ]; then DRY_RUN=true; fi
if [ "${AITOOLS_FORCE:-0}" = "1" ]; then FORCE_RUN=true; fi

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-python"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use ${SCRIPT_NAME}.ps1 instead."
        exit 1 ;;
esac

# --- Helpers ---

# Compare two major.minor strings: returns 0 if $1 > $2, else 1
minor_gt() {
    local a_maj="${1%%.*}" a_min="${1#*.}"
    local b_maj="${2%%.*}" b_min="${2#*.}"
    if [ "$((10#$a_maj))" -gt "$((10#$b_maj))" ]; then return 0; fi
    if [ "$((10#$a_maj))" -lt "$((10#$b_maj))" ]; then return 1; fi
    [ "$((10#$a_min))" -gt "$((10#$b_min))" ]
}

# Log captured stderr from a temp file at detail level and remove the file
flush_err_file() {
    local ef="$1" label="$2"
    if [ -n "$ef" ] && [ -f "$ef" ]; then
        if [ -s "$ef" ]; then
            while IFS= read -r _eline; do
                if [ -n "$_eline" ]; then log_detail "$label stderr: $_eline"; fi
            done < "$ef"
        fi
        rm -f "$ef"
    fi
}

# Run `uv python install ...` with captured output and error reporting
run_uv_install() {
    local rc=0 out=""
    out=$(uv python install "$@" 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then
        # error_reason logs the output as detail lines
        write_error "python" "uv python install failed" "$(error_reason "$out" "$rc")"
        return 1
    fi
    if [ -n "$out" ]; then
        printf '%s\n' "$out" | while IFS= read -r _line; do
            if [ -n "$_line" ]; then log "$_line"; fi
        done
    fi
    return 0
}

# Run `uv python upgrade` to keep all installed managed minors patch-fresh
run_uv_upgrade() {
    if [ "$HAS_UPGRADE" -ne 1 ]; then
        return 0
    fi
    log "Upgrading uv-managed Python patch versions..."
    local rc=0 out=""
    out=$(uv python upgrade 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then
        write_warn "python" "uv python upgrade failed: $(error_reason "$out" "$rc")"
        return 0
    fi
    if [ -n "$out" ]; then
        printf '%s\n' "$out" | while IFS= read -r _line; do
            if [ -n "$_line" ]; then log "$_line"; fi
        done
    fi
    return 0
}

# Probe python3 on PATH without merging stderr into version parsing.
# Sets PY_FOUND (0|1), PY_IS_UV (0|1), PY_PATH, PY_VERSION.
PY_FOUND=0
PY_IS_UV=0
PY_PATH=""
PY_VERSION=""
probe_uv_python() {
    PY_FOUND=0
    PY_IS_UV=0
    PY_PATH=""
    PY_VERSION=""
    hash -r 2>/dev/null || true
    if ! command -v python3 >/dev/null 2>&1; then
        return 0
    fi
    PY_FOUND=1
    PY_PATH=$(command -v python3)

    local err_file="" ver_raw="" ver_rc=0
    # A failed mktemp is checked below; falls back to /dev/null
    err_file=$(mktemp "${TMPDIR:-/tmp}/setup-python-ver.XXXXXX") || err_file=""
    if [ -n "$err_file" ]; then
        ver_raw=$(python3 --version 2>"$err_file") || ver_rc=$?
        flush_err_file "$err_file" "python3 --version"
    else
        # 2>/dev/null: mktemp failed; stdout is checked immediately below
        ver_raw=$(python3 --version 2>/dev/null) || ver_rc=$?
    fi
    if [ "$ver_rc" -eq 0 ] && [ -n "$ver_raw" ]; then
        PY_VERSION=$(printf '%s\n' "$ver_raw" | perl -ne 's/\r?\n\z//; if (/^Python\s+\S/) { $v = $_ unless defined $v } END { print $v if defined $v }')
    fi
    if [ -z "$PY_VERSION" ]; then
        PY_VERSION="version unknown"
    fi

    local uv_bin_dir="${UV_PYTHON_BIN_DIR:-}"
    while [[ "$uv_bin_dir" == */ ]]; do uv_bin_dir="${uv_bin_dir%/}"; done
    case "$PY_PATH" in
        *"/uv/"*|"$HOME/.local/bin/"*)
            PY_IS_UV=1 ;;
        *)
            if [ -n "$uv_bin_dir" ] && [[ "$PY_PATH" == "$uv_bin_dir/"* ]]; then
                PY_IS_UV=1
            fi ;;
    esac
}

# Emit final verification OK/ERROR rows for python3 on PATH
report_python_verification() {
    probe_uv_python
    if [ "$PY_FOUND" -eq 1 ]; then
        if [ "$PY_IS_UV" -eq 1 ]; then
            log_ok "$PY_VERSION (uv-managed at $PY_PATH)"
            write_summary OK "python" "$PY_VERSION (uv)"
        else
            # python3 found, but not the uv shim -- PATH ordering issue.
            # Name the ACTUAL shadowing dir (parent of the resolved binary) instead
            # of assuming /usr/bin: on macOS the shadow is usually Homebrew's
            # /opt/homebrew/bin (a python@3.x formula), not the system /usr/bin.
            # A shadowed managed tool is an error, plus an ACTION (D-TS11).
            local shadow_dir
            shadow_dir=$(dirname "$PY_PATH")
            write_error "python" "shadowed" "python3 resolves to $PY_PATH ($PY_VERSION), not the uv shim at $HOME/.local/bin/python3"
            log "$shadow_dir precedes $HOME/.local/bin in PATH -- the uv shim is shadowed"
            write_summary ACTION "" "Put ~/.local/bin before $shadow_dir in PATH -- python3 default"
        fi
    else
        write_error "python" "python3 not on PATH after uv install" "command -v python3 found nothing; ~/.local/bin is probably not on PATH"
        write_summary ACTION "" "Add ~/.local/bin to PATH -- uv python shims"
    fi
}

# Query `uv python list --managed-python --output-format json` (stdout ONLY;
# stderr captured separately so warnings never corrupt JSON).
# Sets LIST_PARSE_OK (0|1), LATEST_MINOR, LATEST_VERSION, HIGHEST_INST_MINOR,
# HIGHEST_INST_VERSION, DEFAULT_MINOR, DEFAULT_VERSION, INSTALLED_COUNT,
# INSTALLED_MINORS.
LIST_PARSE_OK=0
LATEST_MINOR=""
LATEST_VERSION=""
HIGHEST_INST_MINOR=""
HIGHEST_INST_VERSION=""
DEFAULT_MINOR=""
DEFAULT_VERSION=""
INSTALLED_COUNT=0
INSTALLED_MINORS=""

inspect_uv_python_catalog() {
    LIST_PARSE_OK=0
    local err_file="" list_json="" list_rc=0 parsed="" parse_rc=0
    # A failed mktemp is checked below; falls back to /dev/null
    err_file=$(mktemp "${TMPDIR:-/tmp}/setup-python-list.XXXXXX") || err_file=""
    if [ -n "$err_file" ]; then
        list_json=$(uv python list --managed-python --output-format json 2>"$err_file") || list_rc=$?
        flush_err_file "$err_file" "uv python list"
    else
        # 2>/dev/null: mktemp failed; exit code and stdout checked immediately below
        list_json=$(uv python list --managed-python --output-format json 2>/dev/null) || list_rc=$?
    fi
    if [ "$list_rc" -ne 0 ] || [ -z "$list_json" ]; then
        log_detail "uv python list --managed-python --output-format json failed (exit $list_rc)"
        return 0
    fi

    # Parse JSON via core Perl JSON::PP (no python3 dependency on fresh machines).
    # Filter: implementation == "cpython", variant == "default", version == M.m.p.
    parsed=$(printf '%s' "$list_json" | perl -MJSON::PP -0777 -e '
        use strict;
        use warnings;
        my $raw = do { local $/; <STDIN> };
        my $arr = eval { JSON::PP::decode_json($raw) };
        exit(1) unless ref($arr) eq "ARRAY";

        sub cmp_v {
            my ($a, $b) = @_;
            return ($a->[0] <=> $b->[0]) || ($a->[1] <=> $b->[1]) || ($a->[2] <=> $b->[2]);
        }

        my ($latest, $h_inst, $def);
        my %inst_minors;
        my $uv_bin_dir = $ENV{UV_PYTHON_BIN_DIR} // "";
        $uv_bin_dir =~ s{[/\\]+\z}{};

        for my $item (@$arr) {
            next unless ref($item) eq "HASH";
            next unless ($item->{implementation} // "") eq "cpython";
            next unless ($item->{variant} // "") eq "default";
            my $ver = $item->{version} // "";
            next unless $ver =~ /^(\d+)\.(\d+)\.(\d+)$/;
            my $t = [int($1), int($2), int($3), "$1.$2", $ver];

            if (!$latest || cmp_v($t, $latest) > 0) { $latest = $t; }

            my $p = $item->{path};
            if (defined $p && length($p) > 0) {
                $inst_minors{"$1.$2"} = 1;
                if (!$h_inst || cmp_v($t, $h_inst) > 0) { $h_inst = $t; }
                (my $base = $p) =~ s{.*[/\\]}{};
                (my $parent = $p) =~ s{[/\\][^/\\]*\z}{};
                $parent =~ s{[/\\]+\z}{};
                my $is_default_shim = 0;
                if (($base eq "python3" || $base eq "python") && $p !~ m{[/\\]uv[/\\]python[/\\]}i) {
                    if ($parent =~ m{(?:^|[/\\])\.local[/\\]bin\z}i || (length($uv_bin_dir) > 0 && $parent eq $uv_bin_dir)) {
                        $is_default_shim = 1;
                    }
                }
                if ($is_default_shim) {
                    if (!$def || cmp_v($t, $def) > 0) { $def = $t; }
                }
            }
        }

        exit(1) unless $latest;
        my @minors = sort {
            my ($am, $an) = split /\./, $a;
            my ($bm, $bn) = split /\./, $b;
            ($am <=> $bm) || ($an <=> $bn);
        } keys %inst_minors;

        print join("|",
            $latest->[3], $latest->[4],
            ($h_inst ? $h_inst->[3] : ""), ($h_inst ? $h_inst->[4] : ""),
            ($def    ? $def->[3]    : ""), ($def    ? $def->[4]    : ""),
            scalar(@minors),
            join(",", @minors)
        ), "\n";
    ') || parse_rc=$?

    if [ "$parse_rc" -ne 0 ] || [ -z "$parsed" ]; then
        log_detail "Failed to parse uv python list JSON output (exit $parse_rc)"
        return 0
    fi

    IFS='|' read -r LATEST_MINOR LATEST_VERSION HIGHEST_INST_MINOR HIGHEST_INST_VERSION DEFAULT_MINOR DEFAULT_VERSION INSTALLED_COUNT INSTALLED_MINORS <<< "$parsed"
    if [ -n "$LATEST_MINOR" ]; then
        LIST_PARSE_OK=1
    fi
}

# --- Require uv (the manager) ---
hash -r 2>/dev/null || true
if ! command -v uv >/dev/null 2>&1; then
    write_error "python" "uv not installed" "uv is not on PATH; setup-uv must run before setup-python"
    exit 1
fi

# --- Feature-detect uv capabilities ---
# || true: help output is checked immediately below
UV_INSTALL_HELP=$(uv python install --help 2>&1) || true
UV_LIST_HELP=$(uv python list --help 2>&1) || true

HAS_UPGRADE=0
UPGRADE_ARGS=()
if [[ "$UV_INSTALL_HELP" == *"--upgrade"* ]]; then
    HAS_UPGRADE=1
    UPGRADE_ARGS=(--upgrade)
else
    UV_VER=$(uv --version 2>/dev/null || echo "uv")
    write_action "python" "$UV_VER is too old for 'uv python install --upgrade' (installing without it) -- upgrade uv" "Upgrade uv, then re-run aitools install"
fi

HAS_LIST_JSON=0
if [[ "$UV_LIST_HELP" == *"--output-format"* ]]; then
    HAS_LIST_JSON=1
else
    if [ "$HAS_UPGRADE" -eq 1 ]; then
        UV_VER=$(uv --version 2>/dev/null || echo "uv")
        write_action "python" "$UV_VER is too old for 'uv python list --output-format json' (cannot detect newer Python minor releases) -- upgrade uv" "Upgrade uv, then re-run aitools install"
    else
        log_detail "uv also lacks 'uv python list --output-format json'; falling back to unpinned install"
    fi
fi

# --- Inspect catalog & decide action ---
if [ "$HAS_LIST_JSON" -eq 1 ]; then
    inspect_uv_python_catalog
fi

if [ "$LIST_PARSE_OK" -ne 1 ]; then
    # Graceful fallback when uv is too old for JSON output or catalog failed
    if [ "$HAS_LIST_JSON" -eq 1 ]; then
        write_warn "python" "could not inspect available Python versions via uv python list -- falling back to unpinned uv python install"
    fi
    if $DRY_RUN; then
        log "[DRY RUN] Would run unpinned uv python install --default"
        write_summary OK "python" "dry-run: would install/upgrade"
    else
        log "Installing/updating default uv-managed Python (unpinned fallback)..."
        if run_uv_install --default ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"} --preview-features python-install-default; then
            report_python_verification
        fi
    fi
elif [ "$INSTALLED_COUNT" -eq 0 ]; then
    # --- Fresh machine: install latest stable minor as default ---
    if $DRY_RUN; then
        log "[DRY RUN] Would install latest stable uv-managed Python $LATEST_VERSION ($LATEST_MINOR) as default"
        write_summary OK "python" "dry-run: would install $LATEST_MINOR"
    else
        log "Installing latest stable uv-managed Python $LATEST_VERSION ($LATEST_MINOR) as default..."
        if run_uv_install "$LATEST_MINOR" --default ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"} --preview-features python-install-default; then
            report_python_verification
        fi
    fi
elif ! minor_gt "$LATEST_MINOR" "$HIGHEST_INST_MINOR"; then
    # --- Already on latest (or newer) stable minor: patch upgrade only ---
    if $DRY_RUN; then
        if [ "$HIGHEST_INST_VERSION" != "$LATEST_VERSION" ]; then
            log "[DRY RUN] Would patch-upgrade uv-managed Python ($HIGHEST_INST_VERSION -> $LATEST_VERSION) via uv python upgrade"
            write_summary OK "python" "dry-run: would upgrade $HIGHEST_INST_MINOR"
        else
            log "[DRY RUN] uv-managed Python $HIGHEST_INST_VERSION is already on latest minor ($LATEST_MINOR)"
            write_summary OK "python" "dry-run: up to date ($HIGHEST_INST_VERSION)"
        fi
    else
        if [ -z "$DEFAULT_MINOR" ]; then
            log "Setting uv-managed Python $HIGHEST_INST_MINOR as default and upgrading patches..."
            if run_uv_install "$HIGHEST_INST_MINOR" --default ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"} --preview-features python-install-default; then
                report_python_verification
            fi
        elif [ "$HAS_UPGRADE" -eq 1 ]; then
            run_uv_upgrade
            report_python_verification
        else
            log "Ensuring uv-managed Python $DEFAULT_MINOR is installed..."
            if run_uv_install "$DEFAULT_MINOR" --default --preview-features python-install-default; then
                report_python_verification
            fi
        fi
    fi
else
    # --- Newer stable minor/major release available ---
    OLD_MINOR="${DEFAULT_MINOR:-$HIGHEST_INST_MINOR}"
    OLD_VERSION="${DEFAULT_VERSION:-$HIGHEST_INST_VERSION}"

    if $DRY_RUN; then
        log "[DRY RUN] Newer stable Python available: $LATEST_VERSION (current: $OLD_VERSION)"
        if $FORCE_RUN || ! tty_interactive; then
            log "[DRY RUN] Non-interactive/--force would install Python $LATEST_MINOR alongside $OLD_MINOR and set $LATEST_MINOR as default"
        else
            log "[DRY RUN] Interactive run would prompt to [u]pgrade or [i]nstall Python $LATEST_MINOR (currently $OLD_VERSION)"
        fi
        write_summary OK "python" "dry-run: $OLD_MINOR -> $LATEST_MINOR"
    elif $FORCE_RUN || ! tty_interactive; then
        # --force or non-interactive: install latest alongside old minor and set default
        log "Newer stable Python $LATEST_VERSION available (current: $OLD_VERSION) -- installing $LATEST_MINOR alongside $OLD_MINOR and setting as default..."
        if run_uv_install "$LATEST_MINOR" --default ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"} --preview-features python-install-default; then
            report_python_verification
        fi
    else
        # Interactive TTY: prompt via read_menu_choice (interactive-menus.md)
        printf '\n[PYTHON] Newer stable Python release available: %s (current: %s)\n\n' "$LATEST_VERSION" "$OLD_VERSION" > /dev/tty
        printf '  [u]pgrade : replace Python %s with %s as default (uninstalls %s)\n' "$OLD_MINOR" "$LATEST_MINOR" "$OLD_MINOR" > /dev/tty
        printf '  [i]nstall : install Python %s alongside %s (asks whether to set as default)\n' "$LATEST_MINOR" "$OLD_MINOR" > /dev/tty
        printf '  [s]kip    : stay on Python %s (patch-upgrade only; asked again next run)\n' "$OLD_MINOR" > /dev/tty
        printf '  [x]abort  : stop this script (exit 2)\n' > /dev/tty

        py_choice=""
        read_menu_choice py_choice "u i s x" s "skip (stay on Python $OLD_MINOR)" "python minor upgrade" "  choice [u/i/s/x]: "

        case "$py_choice" in
            u)
                log "Upgrading uv-managed Python from $OLD_MINOR to $LATEST_MINOR (will replace $OLD_MINOR after verification)..."
                if run_uv_install "$LATEST_MINOR" --default ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"} --preview-features python-install-default; then
                    # CRITICAL UNINSTALL SAFETY GUARD:
                    # Never uninstall OLD_MINOR until python3 resolves to the new
                    # LATEST_MINOR uv-managed shim.
                    probe_uv_python
                    if [ "$PY_FOUND" -ne 1 ] || [ "$PY_IS_UV" -ne 1 ] || [[ "$PY_VERSION" != "Python ${LATEST_MINOR}."* ]]; then
                        write_error "python" "upgrade verification failed" "expected uv-managed Python $LATEST_MINOR after install, got ${PY_PATH:-not found} (${PY_VERSION:-unknown}); kept Python $OLD_MINOR installed"
                    else
                        log "Verified $PY_VERSION at $PY_PATH -- uninstalling replaced Python $OLD_MINOR..."
                        UNINST_RC=0
                        UNINST_OUT=$(uv python uninstall "$OLD_MINOR" 2>&1) || UNINST_RC=$?
                        if [ "$UNINST_RC" -ne 0 ]; then
                            write_warn "python" "installed Python $LATEST_MINOR as default, but could not uninstall Python $OLD_MINOR: $(error_reason "$UNINST_OUT" "$UNINST_RC")"
                        else
                            log_ok "Replaced Python $OLD_MINOR with $LATEST_MINOR (uninstalled $OLD_MINOR)"
                            if [ "$INSTALLED_COUNT" -gt 1 ]; then
                                other_minors=""
                                IFS=',' read -r -a _minors_arr <<< "$INSTALLED_MINORS"
                                for _m in "${_minors_arr[@]}"; do
                                    if [ -n "$_m" ] && [ "$_m" != "$OLD_MINOR" ]; then
                                        other_minors="${other_minors:+${other_minors},}$_m"
                                    fi
                                done
                                if [ -n "$other_minors" ]; then
                                    log "Other installed Python minors ($other_minors) were left untouched"
                                fi
                            fi
                        fi
                        log_ok "$PY_VERSION (uv-managed at $PY_PATH)"
                        write_summary OK "python" "$PY_VERSION (uv)"
                    fi
                fi
                ;;
            i)
                set_default=""
                read_menu_choice set_default "y yes n no" n "keep Python $OLD_MINOR as default" "python default" "  Set Python $LATEST_MINOR as default? [y/n]: "
                case "$set_default" in
                    y|yes)
                        log "Installing uv-managed Python $LATEST_MINOR alongside $OLD_MINOR and setting as default..."
                        if run_uv_install "$LATEST_MINOR" --default ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"} --preview-features python-install-default; then
                            report_python_verification
                        fi
                        ;;
                    *)
                        log "Installing uv-managed Python $LATEST_MINOR alongside $OLD_MINOR (keeping $OLD_MINOR as default)..."
                        if run_uv_install "$LATEST_MINOR" ${UPGRADE_ARGS[@]+"${UPGRADE_ARGS[@]}"}; then
                            run_uv_upgrade
                            report_python_verification
                        fi
                        ;;
                esac
                ;;
            s)
                log "Skipping Python $LATEST_MINOR (staying on $OLD_MINOR; will ask again on next interactive run)"
                run_uv_upgrade
                report_python_verification
                ;;
            x)
                _managed_abort
                ;;
        esac
    fi
fi

# --- pip note ---
# uv-managed CPython bundles pip; prefer `uv pip` for project work.
if ! $DRY_RUN && [ "$ERRORS" -eq 0 ]; then
    if command -v pip3 >/dev/null 2>&1; then
        # 2>/dev/null: informational pip check only; falls back to placeholder string
        log_ok "pip available: $(pip3 --version 2>/dev/null || echo 'version unknown')"
    else
        log "pip not on PATH as a standalone command -- use 'uv pip' or 'python3 -m pip'"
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
