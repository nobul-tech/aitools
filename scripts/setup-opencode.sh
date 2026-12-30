#!/usr/bin/env bash
# setup-opencode.sh -- Installs/upgrades OpenCode CLI V2 (anomalyco/opencode) on macOS and Linux.
# Safe to re-run -- upgrades on every run (no silent skip) via the Phase-2-approved
# channel per OS (RFI e7bd-25 = Yes):
#   macOS: Official Homebrew Tap (`brew install anomalyco/tap/opencode-v2` /
#          `brew upgrade anomalyco/tap/opencode-v2`), uninstalling conflicting legacy V1
#          tap (`anomalyco/tap/opencode`) or lagging `homebrew-core` (`opencode`) first,
#          and migrating non-preferred curl (`~/.opencode/bin/opencode`) or npm shadows.
#   Linux: Official V2 installer (`curl -fsSL https://opencode.ai/v2/install` downloaded
#          to a temp file and executed with `--no-modify-path`), symlinked at
#          `~/.local/bin/opencode -> ~/.opencode/bin/opencode`; reruns upgrade V2 via
#          `opencode upgrade` or migrate V1 (< 2.0.0) via the V2 curl installer.
#
# Enforces minimum safe version 2.2.6 (CVE-2026-154438), emits a non-destructive notice
# when a running shared daemon (`opencode service status`) is older than the installed CLI
# (never stops or restarts a running daemon), and checks auth read-only via
# `opencode auth list --format json` (never calls `opencode auth export`).
#
# Platform: macOS and Linux (Windows lives in setup-opencode.ps1).
# Install source and platform status: the /tool-registry skill, entry "opencode",
# and reference/evaluations/opencode-multiplatform-2026-12-29.md.
#
# Usage: setup-opencode.sh [--dry-run] [--help]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_PLATFORM / AITOOLS_OPENCODE_PLATFORM  macos|linux override for POSIX tests
#   AITOOLS_OPENCODE_BREW_PREFIX                  Homebrew prefix override for offline tests
#   AITOOLS_OPENCODE_INSTALL_URL                  Linux V2 installer URL override

set -euo pipefail

# Capture optional test platform override before aitools-lib.sh derives AITOOLS_PLATFORM
# from uname -s (the OS guard below still checks real uname -s unconditionally).
_OPENCODE_PLATFORM_OVERRIDE="${AITOOLS_OPENCODE_PLATFORM:-${AITOOLS_PLATFORM:-}}"

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-opencode"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use setup-opencode.ps1."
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
        "Usage: setup-opencode.sh [--dry-run] [--help]" \
        "" \
        "Installs or upgrades OpenCode CLI V2 (anomalyco/opencode) on macOS (Homebrew tap)" \
        "and Linux (official V2 curl installer with --no-modify-path)." \
        "Safe to re-run -- upgrades on every run; never auto-restarts a running daemon." \
        "" \
        "Options:" \
        "  --dry-run    Preview actions without installing, upgrading, or uninstalling (same as AITOOLS_DRY_RUN=1)" \
        "  --help, -h   Show this help message and exit 0"
    exit 0
fi
if [ "${AITOOLS_DRY_RUN:-}" = "1" ]; then
    DRY_RUN=true
fi

OPENCODE_MIN_VERSION="2.2.6"
OPENCODE_INSTALL_URL="${AITOOLS_OPENCODE_INSTALL_URL:-https://opencode.ai/v2/install}"
OPENCODE_BREW_FORMULA="anomalyco/tap/opencode-v2"
OPENCODE_BREW_V1_TAP="anomalyco/tap/opencode"
OPENCODE_BREW_CORE="opencode"

# --- Target platform ---
TARGET_PLATFORM="$AITOOLS_PLATFORM"
case "$_OPENCODE_PLATFORM_OVERRIDE" in
    macos|linux) TARGET_PLATFORM="$_OPENCODE_PLATFORM_OVERRIDE" ;;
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

# Log captured command output to deploy.log as detail lines (blank lines skipped).
write_output_detail() { # label, output
    local line
    while IFS= read -r line; do
        if [ -n "${line// /}" ]; then log_detail "$1: $line"; fi
    done <<< "$2"
}

# Canonicalize a directory path for reliable comparisons across symlinks (e.g. /var -> /private/var).
canon_dir() {
    local d="$1" out=""
    if [ -d "$d" ]; then
        out=$(cd "$d" && pwd -P) || out="$d"
        printf '%s' "$out"
    else
        printf '%s' "$d"
    fi
}

# Extract semver X.Y.Z from `opencode --version` (accepts V2 `opencode v2.7.0`,
# V1 bare `1.19.6`, and legacy Go `0.x.y`). Returns 0 with X.Y.Z on stdout, or 1 on failure.
read_opencode_version() { # [binary_path_or_name]
    local bin="${1:-opencode}" out="" rc=0 ver=""
    out=$("$bin" --version 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
        ver=$(printf '%s\n' "$out" | perl -ne 'next if $done; if (/(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])/) { print "$1\n"; $done = 1 }')
    fi
    if [ -n "$ver" ]; then
        printf '%s' "$ver"
        return 0
    fi
    write_output_detail "opencode --version (exit $rc)" "$out"
    return 1
}

# Semantic version less-than comparison (numeric base-10, not lexicographic).
# Returns 0 if $1 < $2, 1 otherwise.
semver_lt() {
    local a_base="${1%%-*}" b_base="${2%%-*}"
    local a1=0 a2=0 a3=0 b1=0 b2=0 b3=0
    IFS='.' read -r a1 a2 a3 <<< "$a_base"
    IFS='.' read -r b1 b2 b3 <<< "$b_base"
    a1=$((10#${a1:-0})); a2=$((10#${a2:-0})); a3=$((10#${a3:-0}))
    b1=$((10#${b1:-0})); b2=$((10#${b2:-0})); b3=$((10#${b3:-0}))
    if [ "$a1" -ne "$b1" ]; then [ "$a1" -lt "$b1" ]; return $?; fi
    if [ "$a2" -ne "$b2" ]; then [ "$a2" -lt "$b2" ]; return $?; fi
    [ "$a3" -lt "$b3" ]
}

# Enforce minimum safe release 2.2.6 (CVE-2026-154438).
check_min_version() { # ver
    local ver="$1"
    if semver_lt "$ver" "$OPENCODE_MIN_VERSION"; then
        write_error "opencode" "version $ver is below minimum safe release $OPENCODE_MIN_VERSION (CVE-2026-154438)" \
            "installed version $ver is < $OPENCODE_MIN_VERSION -- upgrade OpenCode CLI immediately"
        write_summary ACTION "" "Upgrade OpenCode CLI to >= $OPENCODE_MIN_VERSION (CVE-2026-154438)"
        return 1
    fi
    return 0
}

# True when $1 is a symlink pointing into Homebrew's Cellar for opencode-v2.
is_brew_v2_binary() { # bin_path
    local p="$1" target="" rc=0
    [ -n "$p" ] && [ -L "$p" ] || return 1
    # 2>/dev/null: readlink failure treated as non-brew; checked via rc
    target=$(readlink "$p" 2>/dev/null) || rc=$?
    [ "$rc" -eq 0 ] || return 1
    case "$target" in
        *Cellar/opencode-v2/*|*Cellar/opencode-v2) return 0 ;;
    esac
    return 1
}

# True when $1 is $HOME/.opencode/bin/opencode or a symlink resolving to it.
is_curl_opencode_binary() { # bin_path
    local p="$1" want_dir="" p_dir="" target="" rc=0 t_dir="" t_base=""
    [ -n "$p" ] || return 1
    [ -d "$HOME/.opencode/bin" ] || return 1
    want_dir=$(canon_dir "$HOME/.opencode/bin")
    p_dir=$(canon_dir "$(dirname "$p")")
    if [ "$p_dir" = "$want_dir" ] && [ "$(basename "$p")" = "opencode" ]; then
        return 0
    fi
    if [ -L "$p" ]; then
        # 2>/dev/null: readlink failure treated as non-curl; checked via rc
        target=$(readlink "$p" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ] && [ -n "$target" ]; then
            case "$target" in
                /*) t_dir=$(canon_dir "$(dirname "$target")") ;;
                *)  t_dir=$(canon_dir "$(dirname "$p")/$(dirname "$target")") ;;
            esac
            t_base=$(basename "$target")
            if [ "$t_dir" = "$want_dir" ] && [ "$t_base" = "opencode" ]; then
                return 0
            fi
        fi
    fi
    return 1
}

# Print "opencode-ai" or "@opencode/cli" and return 0 when $1 belongs to a global npm install.
detect_npm_opencode_pkg() { # bin_path
    local p="$1" target="" rc=0 npm_pref="" npm_pref_rc=0 list_out="" list_rc=0
    [ -n "$p" ] || return 1
    if is_brew_v2_binary "$p"; then
        return 1
    fi
    if [ -L "$p" ]; then
        # 2>/dev/null: readlink failure checked via rc below
        target=$(readlink "$p" 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            case "$target" in
                *node_modules/opencode-ai/*|*node_modules/opencode-ai)
                    printf 'opencode-ai'
                    return 0 ;;
                *node_modules/@opencode/cli/*|*node_modules/@opencode/cli)
                    printf '@opencode/cli'
                    return 0 ;;
            esac
        fi
    fi
    if command -v npm >/dev/null 2>&1; then
        # 2>/dev/null: npm prefix stderr ignored; checked via npm_pref_rc
        npm_pref=$(npm prefix -g 2>/dev/null) || npm_pref_rc=$?
        if [ "$npm_pref_rc" -eq 0 ] && [ -n "$npm_pref" ]; then
            if [ "$(canon_dir "$(dirname "$p")")" = "$(canon_dir "$npm_pref/bin")" ]; then
                list_rc=0
                list_out=$(npm list -g --depth=0 opencode-ai 2>&1) || list_rc=$?
                if [ "$list_rc" -eq 0 ] && printf '%s\n' "$list_out" | grep -F 'opencode-ai@' >/dev/null; then
                    printf 'opencode-ai'
                    return 0
                fi
                write_output_detail "npm-list-opencode-ai (exit $list_rc)" "$list_out"
                list_rc=0
                list_out=$(npm list -g --depth=0 @opencode/cli 2>&1) || list_rc=$?
                if [ "$list_rc" -eq 0 ] && printf '%s\n' "$list_out" | grep -F '@opencode/cli@' >/dev/null; then
                    printf '@opencode/cli'
                    return 0
                fi
                write_output_detail "npm-list-at-opencode-cli (exit $list_rc)" "$list_out"
            fi
        fi
    fi
    return 1
}

# Non-destructive shared background daemon check (NEVER stops or restarts the daemon).
check_opencode_service_status() { # bin_path installed_ver
    local bin="$1" installed_ver="$2" svc_out="" svc_rc=0 daemon_ver=""
    svc_out=$("$bin" service status 2>&1) || svc_rc=$?
    if [ "$svc_rc" -ne 0 ]; then
        write_output_detail "opencode-service-status (exit $svc_rc)" "$svc_out"
        return 0
    fi
    if printf '%s\n' "$svc_out" | grep -iE 'not running|stopped|inactive' >/dev/null; then
        write_output_detail "opencode-service-status" "$svc_out"
        return 0
    fi
    # Extract semver X.Y.Z without matching IPv4 addresses (e.g. 127.0.0.1).
    daemon_ver=$(printf '%s\n' "$svc_out" | perl -ne '
        next if $done;
        if (/(?:version|ver|cli\/|opencode)[^\n]*?(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])/i) {
            print "$1\n"; $done = 1;
        }
    ')
    if [ -z "$daemon_ver" ]; then
        daemon_ver=$(printf '%s\n' "$svc_out" | perl -ne '
            next if $done;
            if (/(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])/) {
                print "$1\n"; $done = 1;
            }
        ')
    fi
    write_output_detail "opencode-service-status" "$svc_out"
    if [ -n "$daemon_ver" ] && semver_lt "$daemon_ver" "$installed_ver"; then
        write_action "opencode" \
            "running background service ($daemon_ver) is older than CLI ($installed_ver) -- run: opencode service restart" \
            "opencode service restart -- restart shared OpenCode background service to activate $installed_ver"
    fi
    return 0
}

# Return 0 when JSON output from `opencode auth list --format json` indicates
# at least one connected integration; return 1 for [], {}, or empty connections: [].
opencode_auth_json_has_connections() { # raw_json
    local raw="$1" compact="" py_rc=0 node_rc=0
    compact=$(printf '%s' "$raw" | tr -d '[:space:]')
    if [ -z "$compact" ] || [ "$compact" = "[]" ] || [ "$compact" = "{}" ]; then
        return 1
    fi
    if command -v python3 >/dev/null 2>&1; then
        # 2>/dev/null: parser diagnostics suppressed; exit status checked via py_rc
        printf '%s' "$raw" | python3 -c '
import json, sys
def has_auth(node):
    if isinstance(node, list):
        for item in node:
            if isinstance(item, dict):
                if "connections" in item:
                    c = item.get("connections")
                    if isinstance(c, list) and len(c) > 0:
                        return True
                    continue
                if len(item) > 0:
                    return True
            elif item:
                return True
        return False
    if isinstance(node, dict):
        if not node:
            return False
        if "connections" in node and isinstance(node["connections"], list):
            return len(node["connections"]) > 0
        for key in ("integrations", "providers"):
            if key in node and isinstance(node[key], list):
                return has_auth(node[key])
        for val in node.values():
            if isinstance(val, (dict, list)):
                if has_auth(val):
                    return True
            elif val:
                return True
        return False
    return False
try:
    parsed = json.loads(sys.stdin.read())
except Exception:
    sys.exit(1)
sys.exit(0 if has_auth(parsed) else 1)
' >/dev/null 2>&1 || py_rc=$?
        return "$py_rc"
    fi
    if command -v node >/dev/null 2>&1; then
        # 2>/dev/null: parser diagnostics suppressed; exit status checked via node_rc
        printf '%s' "$raw" | node -e '
const fs = require("fs");
function hasAuth(node) {
  if (Array.isArray(node)) {
    for (const item of node) {
      if (item && typeof item === "object" && !Array.isArray(item)) {
        if (Object.prototype.hasOwnProperty.call(item, "connections")) {
          if (Array.isArray(item.connections) && item.connections.length > 0) return true;
          continue;
        }
        if (Object.keys(item).length > 0) return true;
      } else if (item) {
        return true;
      }
    }
    return false;
  }
  if (node && typeof node === "object") {
    const keys = Object.keys(node);
    if (keys.length === 0) return false;
    if (Array.isArray(node.connections)) return node.connections.length > 0;
    for (const k of ["integrations", "providers"]) {
      if (Array.isArray(node[k])) return hasAuth(node[k]);
    }
    for (const v of Object.values(node)) {
      if (v && typeof v === "object") { if (hasAuth(v)) return true; }
      else if (v) { return true; }
    }
    return false;
  }
  return false;
}
try {
  const parsed = JSON.parse(fs.readFileSync(0, "utf8"));
  process.exit(hasAuth(parsed) ? 0 : 1);
} catch {
  process.exit(1);
}
' >/dev/null 2>&1 || node_rc=$?
        return "$node_rc"
    fi
    if printf '%s' "$compact" | grep -F '"connections":[]' >/dev/null && ! printf '%s' "$compact" | grep -E '"connections":\[[^]]' >/dev/null; then
        return 1
    fi
    return 0
}

# Read-only auth check via `opencode auth list --format json` (NEVER calls `auth export`).
check_opencode_auth_status() { # bin_path
    local bin="$1" auth_out="" auth_rc=0
    auth_out=$("$bin" auth list --format json 2>&1) || auth_rc=$?
    if [ "$auth_rc" -ne 0 ]; then
        write_output_detail "opencode-auth-list (exit $auth_rc)" "$auth_out"
        write_action "opencode" "not authenticated -- run: opencode auth login" \
            "opencode auth login -- authenticate OpenCode CLI"
        return 0
    fi
    if opencode_auth_json_has_connections "$auth_out"; then
        log_detail "opencode-auth: connected integration(s) detected"
    else
        write_action "opencode" "not authenticated -- run: opencode auth login" \
            "opencode auth login -- authenticate OpenCode CLI"
    fi
    return 0
}

# Verify Homebrew-managed opencode-v2 on PATH after install/upgrade/migration.
verify_mac_brew_result() { # action_verb ("installed"|"upgraded"|"uptodate"|"migrated"), brew_bin_dir, brew_bin_path, prev_ver
    local verb="$1" bdir="$2" bpath="$3" prev="$4"
    local resolved="" ver="" ver_rc=0
    hash -r
    # 2>/dev/null: command -v exits 1 when binary is absent; checked via [ -n "$resolved" ]
    resolved=$(command -v opencode 2>/dev/null) || resolved=""
    if [ -z "$resolved" ]; then
        write_error "opencode" "installed but not on PATH" "command -v opencode found nothing after Homebrew install"
        write_summary ACTION "" "Add ${bdir:-/opt/homebrew/bin} to PATH -- then restart your shell or AI harness"
        return 1
    fi
    if ! is_brew_v2_binary "$resolved"; then
        write_error "opencode" "shadowed" "command -v opencode resolves to $resolved instead of Homebrew (${bpath:-Cellar/opencode-v2})"
        write_summary ACTION "" "Remove $resolved or place ${bdir:-/opt/homebrew/bin} ahead of it in PATH"
        return 1
    fi
    ver=$(read_opencode_version "$resolved") || ver_rc=$?
    if [ "$ver_rc" -ne 0 ] || [ -z "$ver" ]; then
        write_error "opencode" "verification failed" "opencode --version did not return a valid version"
        return 1
    fi
    if ! check_min_version "$ver"; then
        return 1
    fi
    case "$verb" in
        uptodate)
            log_ok "OpenCode CLI already up to date ($ver)" ;;
        upgraded)
            if [ -n "$prev" ] && [ "$prev" != "$ver" ]; then
                log_ok "Upgraded OpenCode CLI ($prev -> $ver)"
            else
                log_ok "OpenCode CLI $ver"
            fi ;;
        migrated)
            log_ok "Migrated to Homebrew ($OPENCODE_BREW_FORMULA): OpenCode CLI $ver" ;;
        *)
            log_ok "OpenCode CLI installed ($ver)" ;;
    esac
    log "Install path: $resolved"
    write_summary OK "opencode" "$(short_detail "$ver")"
    check_opencode_service_status "$resolved" "$ver"
    check_opencode_auth_status "$resolved"
    return 0
}

# Ensure ~/.local/bin/opencode symlink points to target binary with error capture.
ensure_linux_opencode_symlink() { # target_bin
    local target="$1" mk_out="" mk_rc=0 ln_out="" ln_rc=0
    mk_out=$(mkdir -p "$HOME/.local/bin" 2>&1) || mk_rc=$?
    if [ "$mk_rc" -ne 0 ]; then
        write_error "opencode" "failed to create ~/.local/bin" "$(error_reason "$mk_out" "$mk_rc")"
        return 1
    fi
    ln_out=$(ln -sf "$target" "$HOME/.local/bin/opencode" 2>&1) || ln_rc=$?
    if [ "$ln_rc" -ne 0 ]; then
        write_error "opencode" "failed to symlink ~/.local/bin/opencode" "$(error_reason "$ln_out" "$ln_rc")"
        return 1
    fi
    return 0
}

# Download official Linux V2 installer to a temp file and execute with --no-modify-path.
# Never pipes curl straight to bash so download errors are captured and partial files never run.
run_linux_v2_installer() {
    local dl_file="" out_file="" curl_rc=0 curl_out="" inst_rc=0 inst_out=""
    if ! command -v curl >/dev/null 2>&1; then
        write_error "opencode" "curl not found" "curl is not on PATH -- install curl and re-run"
        write_summary ACTION "" "Install curl (e.g. sudo apt-get install -y curl) and re-run"
        return 1
    fi
    if ! dl_file=$(mktemp 2>&1); then
        write_error "opencode" "OpenCode CLI install failed" "mktemp failed for installer download: $dl_file"
        return 1
    fi
    if ! out_file=$(mktemp 2>&1); then
        log_detail "setup-opencode: mktemp failed for capture file ($out_file) -- using /dev/null"
        out_file="/dev/null"
    fi
    curl -fsSL "$OPENCODE_INSTALL_URL" -o "$dl_file" 2>"$out_file" || curl_rc=$?
    if [ "$curl_rc" -ne 0 ]; then
        if [ "$out_file" != "/dev/null" ]; then
            # 2>/dev/null: fallback to empty string if capture file unreadable; curl_rc tracks failure
            curl_out=$(cat "$out_file" 2>/dev/null) || curl_out=""
        fi
        write_error "opencode" "OpenCode CLI download failed (exit $curl_rc)" "$(error_reason "$curl_out" "$curl_rc")"
        if ! rm -f "$dl_file"; then log_detail "setup-opencode: could not remove $dl_file"; fi
        if [ "$out_file" != "/dev/null" ] && ! rm -f "$out_file"; then log_detail "setup-opencode: could not remove $out_file"; fi
        return 1
    fi
    if [ ! -s "$dl_file" ]; then
        write_error "opencode" "OpenCode CLI download failed" "downloaded installer script was empty ($OPENCODE_INSTALL_URL)"
        if ! rm -f "$dl_file"; then log_detail "setup-opencode: could not remove $dl_file"; fi
        if [ "$out_file" != "/dev/null" ] && ! rm -f "$out_file"; then log_detail "setup-opencode: could not remove $out_file"; fi
        return 1
    fi
    inst_out=$(bash "$dl_file" --no-modify-path 2>&1) || inst_rc=$?
    if ! rm -f "$dl_file"; then log_detail "setup-opencode: could not remove $dl_file"; fi
    if [ "$out_file" != "/dev/null" ] && ! rm -f "$out_file"; then log_detail "setup-opencode: could not remove $out_file"; fi
    if [ "$inst_rc" -ne 0 ]; then
        write_error "opencode" "OpenCode CLI install script failed (exit $inst_rc)" "$(error_reason "$inst_out" "$inst_rc")"
        return 1
    fi
    write_output_detail "opencode-v2-install" "$inst_out"
    if [ -x "$HOME/.opencode/bin/opencode" ]; then
        ensure_linux_opencode_symlink "$HOME/.opencode/bin/opencode" || return 1
    fi
    return 0
}

# Clean up known non-preferred macOS shadow binaries ONLY after Homebrew V2 is verified.
cleanup_mac_shadow_after_brew() { # brew_bin_path shadow_path npm_pkg
    local bpath="$1" spath="$2" npkg="$3"
    local bver="" bver_rc=0 rm_rc=0 rm_out="" uninst_rc=0 uninst_out=""
    bver=$(read_opencode_version "$bpath") || bver_rc=$?
    if [ "$bver_rc" -ne 0 ] || [ -z "$bver" ] || ! is_brew_v2_binary "$bpath"; then
        write_error "opencode" "verification failed after brew install" "Homebrew binary ${bpath:-unknown} did not respond to --version; keeping existing copy"
        return 1
    fi
    if semver_lt "$bver" "$OPENCODE_MIN_VERSION"; then
        check_min_version "$bver" || true # error recorded by check_min_version
        return 1
    fi
    if [ -n "$npkg" ]; then
        if command -v npm >/dev/null 2>&1; then
            uninst_out=$(npm uninstall -g "$npkg" 2>&1) || uninst_rc=$?
            if [ "$uninst_rc" -ne 0 ]; then
                write_warn "opencode" "npm uninstall -g $npkg failed: $(error_reason "$uninst_out" "$uninst_rc")"
            else
                write_output_detail "npm-uninstall-$npkg" "$uninst_out"
            fi
        else
            write_warn "opencode" "npm not found on PATH to uninstall old $npkg at $spath"
        fi
    elif [ -e "$HOME/.opencode/bin/opencode" ] || [ -L "$HOME/.opencode/bin/opencode" ]; then
        rm_out=$(rm -f "$HOME/.opencode/bin/opencode" "$HOME/.opencode/bin/opencode2" 2>&1) || rm_rc=$?
        if [ "$rm_rc" -ne 0 ]; then
            write_warn "opencode" "could not remove shadowing curl binary $(display_path "$HOME/.opencode/bin/opencode"): $(error_reason "$rm_out" "$rm_rc")"
        else
            log "Removed shadowing curl binary $(display_path "$HOME/.opencode/bin/opencode")"
        fi
    fi
    hash -r
    return 0
}

if $DRY_RUN; then
    log "[DRY RUN] Preview mode -- nothing will be installed, upgraded, or uninstalled"
fi

case "$TARGET_PLATFORM" in
    macos)
        if ! command -v brew >/dev/null 2>&1; then
            if $DRY_RUN; then
                log "[DRY RUN] Would install OpenCode CLI via Homebrew (brew install $OPENCODE_BREW_FORMULA; brew not currently on PATH)"
                write_summary OK "opencode" "dry-run: would install"
            else
                write_error "opencode" "Homebrew not found" "brew is not on PATH -- install Homebrew first (aitools install Step 1)"
                write_summary ACTION "" "Install Homebrew (https://brew.sh) or run aitools install, then re-run"
            fi
        else
            brew_prefix="${AITOOLS_OPENCODE_BREW_PREFIX:-}"
            if [ -z "$brew_prefix" ]; then
                brew_prefix_rc=0
                # 2>/dev/null: brew --prefix stderr ignored; handled via brew_prefix_rc check
                brew_prefix=$(brew --prefix 2>/dev/null) || brew_prefix_rc=$?
                if [ "$brew_prefix_rc" -ne 0 ]; then brew_prefix=""; fi
            fi
            brew_bin_dir=""
            brew_bin_path=""
            if [ -n "$brew_prefix" ]; then
                brew_bin_dir="$brew_prefix/bin"
                brew_bin_path="$brew_prefix/bin/opencode"
            fi

            brew_has_v2=false
            brew_has_v1_tap=false
            brew_has_core=false

            brew_list_rc=0
            brew_list_out=$(brew list --formula "$OPENCODE_BREW_FORMULA" 2>&1) || brew_list_rc=$?
            if [ "$brew_list_rc" -eq 0 ]; then
                brew_has_v2=true
            else
                write_output_detail "brew-list-v2 (exit $brew_list_rc)" "$brew_list_out"
            fi

            brew_v1_rc=0
            brew_v1_out=$(brew list --formula "$OPENCODE_BREW_V1_TAP" 2>&1) || brew_v1_rc=$?
            if [ "$brew_v1_rc" -eq 0 ]; then
                brew_has_v1_tap=true
            else
                write_output_detail "brew-list-v1-tap (exit $brew_v1_rc)" "$brew_v1_out"
            fi

            if ! $brew_has_v1_tap; then
                brew_core_rc=0
                brew_core_out=$(brew list --formula "$OPENCODE_BREW_CORE" 2>&1) || brew_core_rc=$?
                if [ "$brew_core_rc" -eq 0 ]; then
                    brew_has_core=true
                else
                    write_output_detail "brew-list-core (exit $brew_core_rc)" "$brew_core_out"
                fi
            fi

            opencode_path=""
            # 2>/dev/null: command -v exits 1 when absent; checked via [ -n "$opencode_path" ]
            opencode_path=$(command -v opencode 2>/dev/null) || opencode_path=""

            npm_shadow_pkg=""
            npm_shadow_path=""
            if [ -n "$opencode_path" ]; then
                npm_shadow_pkg=$(detect_npm_opencode_pkg "$opencode_path") || npm_shadow_pkg=""
                if [ -n "$npm_shadow_pkg" ]; then
                    npm_shadow_path="$opencode_path"
                fi
            fi
            if [ -z "$npm_shadow_pkg" ] && command -v npm >/dev/null 2>&1; then
                npm_pref_chk=""
                npm_pref_chk_rc=0
                # 2>/dev/null: npm prefix stderr ignored; checked via npm_pref_chk_rc
                npm_pref_chk=$(npm prefix -g 2>/dev/null) || npm_pref_chk_rc=$?
                if [ "$npm_pref_chk_rc" -eq 0 ] && [ -n "$npm_pref_chk" ]; then
                    if [ -e "$npm_pref_chk/bin/opencode" ] || [ -L "$npm_pref_chk/bin/opencode" ]; then
                        npm_shadow_pkg=$(detect_npm_opencode_pkg "$npm_pref_chk/bin/opencode") || npm_shadow_pkg=""
                        if [ -n "$npm_shadow_pkg" ]; then
                            npm_shadow_path="$npm_pref_chk/bin/opencode"
                        fi
                    fi
                fi
            fi
            has_curl_shadow=false
            if [ -e "$HOME/.opencode/bin/opencode" ] || { [ -n "$opencode_path" ] && is_curl_opencode_binary "$opencode_path"; }; then
                has_curl_shadow=true
            fi

            if $DRY_RUN; then
                if $brew_has_v1_tap; then
                    log "[DRY RUN] Would uninstall legacy V1 tap $OPENCODE_BREW_V1_TAP and run: brew install $OPENCODE_BREW_FORMULA"
                    write_summary OK "opencode" "dry-run: would migrate"
                elif $brew_has_core; then
                    log "[DRY RUN] Would uninstall lagging homebrew-core formula $OPENCODE_BREW_CORE and run: brew install $OPENCODE_BREW_FORMULA"
                    write_summary OK "opencode" "dry-run: would migrate"
                elif $brew_has_v2; then
                    cur_ver=""
                    if [ -n "$brew_bin_path" ] && is_brew_v2_binary "$brew_bin_path" && [ -x "$brew_bin_path" ]; then
                        cur_ver=$(read_opencode_version "$brew_bin_path") || cur_ver=""
                    elif [ -n "$opencode_path" ] && is_brew_v2_binary "$opencode_path"; then
                        cur_ver=$(read_opencode_version "$opencode_path") || cur_ver=""
                    fi
                    log "[DRY RUN] Would run: brew upgrade $OPENCODE_BREW_FORMULA (current: ${cur_ver:-unknown})"
                    write_summary OK "opencode" "dry-run: would upgrade"
                elif $has_curl_shadow || [ -n "$npm_shadow_pkg" ]; then
                    log "[DRY RUN] Non-preferred opencode detected (${opencode_path:-~/.opencode/bin/opencode}) -- would migrate to Homebrew $OPENCODE_BREW_FORMULA"
                    write_summary OK "opencode" "dry-run: would migrate"
                else
                    log "[DRY RUN] Would run: brew install $OPENCODE_BREW_FORMULA"
                    write_summary OK "opencode" "dry-run: would install"
                fi
            else
                # Guard 1: Uninstall colliding Homebrew formulae (V1 tap or lagging homebrew-core) BEFORE brew install.
                collision_abort=false
                migrated_channel=false
                if $brew_has_v1_tap; then
                    write_warn "opencode" "legacy V1 Homebrew formula $OPENCODE_BREW_V1_TAP detected (conflicts with opencode-v2) -- uninstalling before installing $OPENCODE_BREW_FORMULA"
                    un_rc=0
                    un_out=$(brew uninstall "$OPENCODE_BREW_V1_TAP" 2>&1) || un_rc=$?
                    if [ "$un_rc" -ne 0 ]; then
                        collision_abort=true
                        write_error "opencode" "brew uninstall $OPENCODE_BREW_V1_TAP failed" "$(error_reason "$un_out" "$un_rc")"
                        write_summary ACTION "" "Run: brew uninstall $OPENCODE_BREW_V1_TAP, then re-run setup-opencode.sh"
                    else
                        write_output_detail "brew-uninstall-v1-tap" "$un_out"
                        migrated_channel=true
                    fi
                elif $brew_has_core; then
                    write_warn "opencode" "lagging homebrew-core formula $OPENCODE_BREW_CORE detected (conflicts with opencode-v2) -- uninstalling before installing $OPENCODE_BREW_FORMULA"
                    un_rc=0
                    un_out=$(brew uninstall "$OPENCODE_BREW_CORE" 2>&1) || un_rc=$?
                    if [ "$un_rc" -ne 0 ]; then
                        collision_abort=true
                        write_error "opencode" "brew uninstall $OPENCODE_BREW_CORE failed" "$(error_reason "$un_out" "$un_rc")"
                        write_summary ACTION "" "Run: brew uninstall $OPENCODE_BREW_CORE, then re-run setup-opencode.sh"
                    else
                        write_output_detail "brew-uninstall-core" "$un_out"
                        migrated_channel=true
                    fi
                fi

                if ! $collision_abort; then
                    if $brew_has_v2; then
                        prev_ver=""
                        if [ -n "$brew_bin_path" ] && is_brew_v2_binary "$brew_bin_path" && [ -x "$brew_bin_path" ]; then
                            prev_ver=$(read_opencode_version "$brew_bin_path") || prev_ver=""
                        elif [ -n "$opencode_path" ] && is_brew_v2_binary "$opencode_path"; then
                            prev_ver=$(read_opencode_version "$opencode_path") || prev_ver=""
                        fi
                        log "OpenCode CLI (${prev_ver:-unknown}) already installed via Homebrew -- checking for updates..."

                        upg_rc=0
                        upg_out=$(brew upgrade "$OPENCODE_BREW_FORMULA" 2>&1) || upg_rc=$?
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
                            cur_ver=""
                            if [ -n "$opencode_path" ] && is_brew_v2_binary "$opencode_path"; then
                                cur_ver=$(read_opencode_version "$opencode_path") || cur_ver=""
                            elif [ -n "$brew_bin_path" ] && is_brew_v2_binary "$brew_bin_path" && [ -x "$brew_bin_path" ]; then
                                cur_ver=$(read_opencode_version "$brew_bin_path") || cur_ver=""
                            fi
                            if [ -n "$cur_ver" ] && ! semver_lt "$cur_ver" "$OPENCODE_MIN_VERSION"; then
                                if [ -n "$opencode_path" ] && ! is_brew_v2_binary "$opencode_path"; then
                                    write_warn "opencode" "brew upgrade failed: $(error_reason "$upg_out" "$upg_rc")"
                                    write_error "opencode" "shadowed" "command -v opencode resolves to $opencode_path instead of Homebrew (${brew_bin_path:-Cellar/opencode-v2})"
                                    write_summary ACTION "" "Remove $opencode_path or place ${brew_bin_dir:-/opt/homebrew/bin} ahead of it in PATH"
                                else
                                    write_warn "opencode" "brew upgrade failed: $(error_reason "$upg_out" "$upg_rc")"
                                    write_summary OK "opencode" "$(short_detail "$cur_ver")"
                                    check_opencode_service_status "${opencode_path:-$brew_bin_path}" "$cur_ver"
                                    check_opencode_auth_status "${opencode_path:-$brew_bin_path}"
                                fi
                            else
                                write_error "opencode" "brew upgrade failed" "$(error_reason "$upg_out" "$upg_rc")"
                            fi
                        else
                            if ! $upg_uptodate; then
                                write_output_detail "brew-upgrade-opencode-v2" "$upg_out"
                            fi
                            cleanup_ok=true
                            if $has_curl_shadow; then
                                write_warn "opencode" "non-preferred curl install detected at $(display_path "$HOME/.opencode/bin/opencode") shadowing Homebrew -- removing curl binary after Homebrew verification"
                                cleanup_mac_shadow_after_brew "$brew_bin_path" "$HOME/.opencode/bin/opencode" "" || cleanup_ok=false
                                migrated_channel=true
                            fi
                            if [ -n "$npm_shadow_pkg" ]; then
                                npm_target="${npm_shadow_path:-$opencode_path}"
                                is_colliding_npm=false
                                if [ -n "$brew_bin_dir" ] && [ -n "$npm_target" ] && [ "$(canon_dir "$(dirname "$npm_target")")" = "$(canon_dir "$brew_bin_dir")" ]; then
                                    is_colliding_npm=true
                                fi
                                if $is_colliding_npm; then
                                    write_warn "opencode" "npm $npm_shadow_pkg at $npm_target collides with Homebrew prefix -- uninstalling npm and relinking Homebrew"
                                    if ! command -v npm >/dev/null 2>&1; then
                                        cleanup_ok=false
                                        write_error "opencode" "cannot migrate colliding npm install" "npm not found on PATH to uninstall $npm_shadow_pkg"
                                    else
                                        un_rc=0; un_out=$(npm uninstall -g "$npm_shadow_pkg" 2>&1) || un_rc=$?
                                        if [ "$un_rc" -ne 0 ]; then
                                            cleanup_ok=false
                                            write_error "opencode" "npm uninstall -g $npm_shadow_pkg failed" "$(error_reason "$un_out" "$un_rc")"
                                        else
                                            link_rc=0; link_out=$(brew link "$OPENCODE_BREW_FORMULA" 2>&1) || link_rc=$?
                                            if [ "$link_rc" -ne 0 ]; then
                                                cleanup_ok=false
                                                write_error "opencode" "brew link $OPENCODE_BREW_FORMULA failed" "$(error_reason "$link_out" "$link_rc")"
                                            else
                                                migrated_channel=true
                                            fi
                                        fi
                                    fi
                                else
                                    write_warn "opencode" "npm $npm_shadow_pkg at $npm_target shadows Homebrew -- uninstalling global npm copy"
                                    cleanup_mac_shadow_after_brew "$brew_bin_path" "$npm_target" "$npm_shadow_pkg" || cleanup_ok=false
                                    migrated_channel=true
                                fi
                            fi

                            if $cleanup_ok; then
                                if $migrated_channel; then
                                    verify_mac_brew_result "migrated" "$brew_bin_dir" "$brew_bin_path" "$prev_ver" || true # errors recorded via write_error
                                elif $upg_uptodate; then
                                    verify_mac_brew_result "uptodate" "$brew_bin_dir" "$brew_bin_path" "$prev_ver" || true # errors recorded via write_error
                                else
                                    verify_mac_brew_result "upgraded" "$brew_bin_dir" "$brew_bin_path" "$prev_ver" || true # errors recorded via write_error
                                fi
                            fi
                        fi
                    else
                        # Fresh Homebrew V2 install (possibly migrating from curl, npm, or removed V1/core formula).
                        npm_target="${npm_shadow_path:-$opencode_path}"
                        colliding_npm_pre=false
                        if [ -n "$npm_shadow_pkg" ] && [ -n "$brew_bin_dir" ] && [ -n "$npm_target" ] && [ "$(canon_dir "$(dirname "$npm_target")")" = "$(canon_dir "$brew_bin_dir")" ]; then
                            colliding_npm_pre=true
                        fi

                        if $has_curl_shadow; then
                            write_warn "opencode" "non-preferred curl install detected at $(display_path "$HOME/.opencode/bin/opencode") -- migrating to Homebrew $OPENCODE_BREW_FORMULA"
                            migrated_channel=true
                        fi
                        if [ -n "$npm_shadow_pkg" ]; then
                            write_warn "opencode" "non-preferred npm package $npm_shadow_pkg at $npm_target -- migrating to Homebrew $OPENCODE_BREW_FORMULA"
                            migrated_channel=true
                        fi
                        if [ -n "$opencode_path" ] && ! $has_curl_shadow && [ -z "$npm_shadow_pkg" ] && ! $migrated_channel; then
                            write_warn "opencode" "non-Homebrew opencode detected at $opencode_path (unknown source -- will not delete)"
                        fi

                        pre_ok=true
                        if $colliding_npm_pre; then
                            if ! command -v npm >/dev/null 2>&1; then
                                pre_ok=false
                                write_error "opencode" "cannot migrate colliding npm install" "npm not found on PATH to uninstall $npm_shadow_pkg at $npm_target"
                                write_summary ACTION "" "Remove $npm_target manually and run: brew install $OPENCODE_BREW_FORMULA"
                            else
                                un_rc=0; un_out=$(npm uninstall -g "$npm_shadow_pkg" 2>&1) || un_rc=$?
                                if [ "$un_rc" -ne 0 ]; then
                                    pre_ok=false
                                    write_error "opencode" "npm uninstall -g $npm_shadow_pkg failed" "$(error_reason "$un_out" "$un_rc")"
                                else
                                    write_output_detail "npm-uninstall-$npm_shadow_pkg" "$un_out"
                                    npm_shadow_pkg=""
                                    npm_shadow_path=""
                                    hash -r
                                fi
                            fi
                        fi

                        if $pre_ok; then
                            log "Installing OpenCode CLI V2 via Homebrew ($OPENCODE_BREW_FORMULA)..."
                            inst_rc=0
                            inst_out=$(brew install "$OPENCODE_BREW_FORMULA" 2>&1) || inst_rc=$?
                            if [ "$inst_rc" -ne 0 ]; then
                                write_error "opencode" "brew install $OPENCODE_BREW_FORMULA failed" "$(error_reason "$inst_out" "$inst_rc")"
                            else
                                write_output_detail "brew-install-opencode-v2" "$inst_out"
                                cleanup_ok=true
                                if $has_curl_shadow; then
                                    cleanup_mac_shadow_after_brew "$brew_bin_path" "$HOME/.opencode/bin/opencode" "" || cleanup_ok=false
                                fi
                                if [ -n "$npm_shadow_pkg" ]; then
                                    cleanup_mac_shadow_after_brew "$brew_bin_path" "${npm_shadow_path:-$opencode_path}" "$npm_shadow_pkg" || cleanup_ok=false
                                fi
                                if $cleanup_ok; then
                                    if $migrated_channel; then
                                        verify_mac_brew_result "migrated" "$brew_bin_dir" "$brew_bin_path" "" || true # errors recorded via write_error
                                    else
                                        verify_mac_brew_result "installed" "$brew_bin_dir" "$brew_bin_path" "" || true # errors recorded via write_error
                                    fi
                                fi
                            fi
                        fi
                    fi
                fi
            fi
        fi
        ;;

    *)
        # Linux (local, claude-code-web, cursor-cloud): official V2 curl installer (--no-modify-path)
        curl_bin="$HOME/.opencode/bin/opencode"
        has_curl_bin=false
        if [ -x "$curl_bin" ]; then
            has_curl_bin=true
        fi

        existing_path=""
        # 2>/dev/null: command -v exits 1 when binary is absent; checked via [ -n "$existing_path" ]
        existing_path=$(command -v opencode 2>/dev/null) || existing_path=""

        npm_shadow_pkg=""
        if [ -n "$existing_path" ] && ! is_curl_opencode_binary "$existing_path"; then
            npm_shadow_pkg=$(detect_npm_opencode_pkg "$existing_path") || npm_shadow_pkg=""
        fi

        if $DRY_RUN; then
            if $has_curl_bin; then
                cur_ver=""
                cur_ver=$(read_opencode_version "$curl_bin") || cur_ver=""
                if [ -n "$cur_ver" ] && ! semver_lt "$cur_ver" "2.0.0"; then
                    log "[DRY RUN] Would run: opencode upgrade (current: $cur_ver) and ensure symlink ~/.local/bin/opencode -> ~/.opencode/bin/opencode"
                else
                    log "[DRY RUN] Would upgrade legacy V1 (${cur_ver:-unknown}) via $OPENCODE_INSTALL_URL (--no-modify-path)"
                fi
                write_summary OK "opencode" "dry-run: would upgrade"
            elif [ -n "$existing_path" ]; then
                log "[DRY RUN] Non-preferred opencode detected at $existing_path -- would install V2 via $OPENCODE_INSTALL_URL (--no-modify-path) and symlink ~/.local/bin/opencode"
                write_summary OK "opencode" "dry-run: would migrate"
            else
                log "[DRY RUN] Would download $OPENCODE_INSTALL_URL, execute with --no-modify-path, and symlink ~/.local/bin/opencode -> ~/.opencode/bin/opencode"
                write_summary OK "opencode" "dry-run: would install"
            fi
        else
            action_verb="installed"
            prev_ver=""
            install_ok=true

            if $has_curl_bin; then
                prev_ver=$(read_opencode_version "$curl_bin") || prev_ver=""
                if [ -n "$prev_ver" ] && ! semver_lt "$prev_ver" "2.0.0"; then
                    log "OpenCode CLI V2 ($prev_ver) already installed -- running opencode upgrade..."
                    upg_rc=0
                    upg_out=$("$curl_bin" upgrade 2>&1) || upg_rc=$?
                    if [ "$upg_rc" -ne 0 ]; then
                        if ! semver_lt "$prev_ver" "$OPENCODE_MIN_VERSION"; then
                            # Standard 3: existing safe V2 binary still works -> WARN + OK
                            write_warn "opencode" "opencode upgrade failed (exit $upg_rc): $(error_reason "$upg_out" "$upg_rc")"
                            action_verb="kept"
                        else
                            install_ok=false
                            write_error "opencode" "opencode upgrade failed (exit $upg_rc)" "$(error_reason "$upg_out" "$upg_rc")"
                        fi
                    else
                        write_output_detail "opencode-upgrade" "$upg_out"
                        if printf '%s\n' "$upg_out" | grep -iE 'already installed|already up to date|upgrade skipped' >/dev/null; then
                            action_verb="uptodate"
                        else
                            action_verb="upgraded"
                        fi
                    fi
                    if $install_ok; then
                        ensure_linux_opencode_symlink "$curl_bin" || install_ok=false
                    fi
                else
                    write_warn "opencode" "legacy V1 OpenCode (${prev_ver:-unknown}) detected at $(display_path "$curl_bin") -- upgrading via official V2 curl installer"
                    action_verb="migrated"
                    run_linux_v2_installer || install_ok=false
                fi
            else
                if [ -n "$existing_path" ]; then
                    write_warn "opencode" "non-preferred opencode detected at $existing_path -- installing official V2 curl channel"
                    action_verb="migrated"
                else
                    log "Installing OpenCode CLI V2 via official curl installer (--no-modify-path)..."
                fi
                run_linux_v2_installer || install_ok=false
            fi

            if $install_ok; then
                # If a known npm shadow existed, uninstall it ONLY after verifying the curl V2 binary.
                if [ -n "$npm_shadow_pkg" ] && [ -x "$curl_bin" ]; then
                    cver=""
                    cver=$(read_opencode_version "$curl_bin") || cver=""
                    if [ -n "$cver" ] && ! semver_lt "$cver" "$OPENCODE_MIN_VERSION"; then
                        if command -v npm >/dev/null 2>&1; then
                            un_rc=0; un_out=$(npm uninstall -g "$npm_shadow_pkg" 2>&1) || un_rc=$?
                            if [ "$un_rc" -ne 0 ]; then
                                write_warn "opencode" "npm uninstall -g $npm_shadow_pkg failed: $(error_reason "$un_out" "$un_rc")"
                            else
                                write_output_detail "npm-uninstall-$npm_shadow_pkg" "$un_out"
                            fi
                        else
                            write_warn "opencode" "npm not found on PATH to uninstall old $npm_shadow_pkg at $existing_path"
                        fi
                    fi
                fi

                hash -r
                resolved=""
                # 2>/dev/null: command -v exits 1 when not on PATH; checked via [ -n "$resolved" ]
                resolved=$(command -v opencode 2>/dev/null) || resolved=""
                if [ -z "$resolved" ]; then
                    if [ -x "$HOME/.local/bin/opencode" ] || [ -x "$curl_bin" ]; then
                        write_error "opencode" "installed but not on PATH" "add ~/.local/bin to PATH and restart your shell"
                        write_summary ACTION "" "Add ~/.local/bin to PATH and restart your shell"
                    else
                        write_error "opencode" "installed but not on PATH" "opencode binary not found after install"
                    fi
                elif ! is_curl_opencode_binary "$resolved"; then
                    write_error "opencode" "shadowed" "command -v opencode resolves to $resolved instead of ~/.local/bin/opencode (~/.opencode/bin/opencode)"
                    write_summary ACTION "" "Remove $resolved or place ~/.local/bin ahead of it in PATH"
                else
                    new_ver=""
                    new_ver_rc=0
                    new_ver=$(read_opencode_version "$resolved") || new_ver_rc=$?
                    if [ "$new_ver_rc" -ne 0 ] || [ -z "$new_ver" ]; then
                        write_error "opencode" "verification failed" "opencode --version did not return a valid version"
                    elif check_min_version "$new_ver"; then
                        case "$action_verb" in
                            uptodate)
                                log_ok "OpenCode CLI already up to date ($new_ver)" ;;
                            kept)
                                log "Keeping existing OpenCode CLI ($new_ver) after upgrade failure" ;;
                            upgraded)
                                if [ -n "$prev_ver" ] && [ "$prev_ver" != "$new_ver" ]; then
                                    log_ok "Upgraded OpenCode CLI ($prev_ver -> $new_ver)"
                                else
                                    log_ok "OpenCode CLI $new_ver"
                                fi ;;
                            migrated)
                                log_ok "Migrated to official V2 curl channel: OpenCode CLI $new_ver" ;;
                            *)
                                log_ok "OpenCode CLI installed ($new_ver)" ;;
                        esac
                        log "Install path: $resolved"
                        write_summary OK "opencode" "$(short_detail "$new_ver")"
                        check_opencode_service_status "$resolved" "$new_ver"
                        check_opencode_auth_status "$resolved"
                    fi
                fi
            fi
        fi
        ;;
esac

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
