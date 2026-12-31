#!/usr/bin/env bash
# setup-user-hooks.sh -- Register multi-harness aitools hooks from ~/.aitools/hooks/ (macOS/Linux)
# Safe to re-run -- read-then-merge with backups, idempotent when configs are up to date.
# Platform: macOS/Linux. On Windows, use setup-user-hooks.ps1.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Unified aitools-lib wrapper over ~/.aitools/bin/register-hooks.py (Q-HAK-2, HAK-9).
# Deterministic deployment order (Q-HAK-4): deploy-harness MUST run first to populate
# ~/.aitools/hooks/hooks-manifest.json and ~/.aitools/bin/register-hooks.py; if any
# prerequisite is missing, this script records an ERROR via write_error and exits 1
# without touching any harness config file.
#
# Managed fields (read-then-merge; all other keys and user hooks preserved):
#   - Claude Code (~/.claude/settings.json): aitools-managed command handlers under hooks.*
#   - Antigravity (~/.gemini/config/hooks.json, single global target per RFI 1d6c-19):
#       aitools-* hook groups only (never creates ~/.gemini/config, never touches
#       config.json or mcp_config.json, never writes plugin-root hooks.json)
#   - Cursor (~/.cursor/hooks.json): version and aitools-managed entries under hooks.*
#   - OpenCode V2 (~/.config/opencode/plugins/aitools/{index.ts,package.json}):
#       thin async TypeScript plugin auto-discovered by OpenCode V2 (never creates
#       ~/.config/opencode or ~/.opencode/, never touches opencode.json)
#   - Legacy ~/.claude/hooks/: backs up and removes only manifest retired/migrated files;
#       user-created hooks are preserved and offered for dotprofile adoption interactively.
# Preserved: permissions, enabledPlugins, all non-hook top-level keys, and user hooks.
#
# Usage: setup-user-hooks.sh [--dry-run] [--force] [--harness <csv>|--harnesses <csv>] [--help]

# --- BEGIN hooks body (extracted by build-deploy) ---
set -euo pipefail

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-user-hooks"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use ${SCRIPT_NAME}.ps1 instead."
        exit 1 ;;
esac

# --- Flag parsing ---
DRY_RUN=false
FORCE=false
HARNESS_ARG="auto"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run)
            DRY_RUN=true
            shift ;;
        --force)
            FORCE=true
            shift ;;
        --harness|--harnesses)
            if [ "$#" -lt 2 ] || [ -z "$2" ]; then
                write_error "claude hooks" "bad arguments" "missing value for $1 (see --help)"
                exit 1
            fi
            HARNESS_ARG="$2"
            shift 2 ;;
        --harness=*)
            HARNESS_ARG="${1#--harness=}"
            if [ -z "$HARNESS_ARG" ]; then
                write_error "claude hooks" "bad arguments" "missing value for --harness (see --help)"
                exit 1
            fi
            shift ;;
        --harnesses=*)
            HARNESS_ARG="${1#--harnesses=}"
            if [ -z "$HARNESS_ARG" ]; then
                write_error "claude hooks" "bad arguments" "missing value for --harnesses (see --help)"
                exit 1
            fi
            shift ;;
        --help|-h)
            perl -ne 'next if $. == 1; last unless /^#/; next if /^# --- (?:BEGIN|END) /; s/^# ?//; print' "${BASH_SOURCE[0]}"
            exit 0 ;;
        *)
            write_error "claude hooks" "bad arguments" "unknown option: $1 (see --help)"
            exit 1 ;;
    esac
done
[ "${AITOOLS_DRY_RUN:-}" = "1" ] && DRY_RUN=true
[ "${AITOOLS_FORCE:-}" = "1" ] && FORCE=true
if [ "$FORCE" = "true" ]; then export AITOOLS_FORCE=1; fi
[ "$DRY_RUN" = "true" ] && log "[DRY RUN] Preview mode -- no files will be written"

# --- Deterministic deployment order check (Q-HAK-4) ---
HOOKS_ROOT="$HOME/.aitools/hooks"
MANIFEST_PATH="$HOOKS_ROOT/hooks-manifest.json"
REGISTER_SCRIPT="$HOME/.aitools/bin/register-hooks.py"

if [ ! -d "$HOOKS_ROOT" ]; then
    write_error "claude hooks" "deploy-harness must run before setup-user-hooks" "missing hooks directory: $(display_path "$HOOKS_ROOT")"
    exit 1
fi
if [ ! -f "$MANIFEST_PATH" ]; then
    write_error "claude hooks" "deploy-harness must run before setup-user-hooks" "missing hook manifest: $(display_path "$MANIFEST_PATH")"
    exit 1
fi
if [ ! -f "$REGISTER_SCRIPT" ]; then
    write_error "claude hooks" "deploy-harness must run before setup-user-hooks" "missing registration engine: $(display_path "$REGISTER_SCRIPT")"
    exit 1
fi

# --- Resolve absolute Python 3.10+ interpreter ---
_resolve_python310() {
    local name cand resolved rc
    for name in python3 python; do
        cand=""
        # 2>/dev/null: command-existence probe with explicit fallback
        cand=$(command -v "$name" 2>/dev/null) || cand=""
        [ -n "$cand" ] || continue
        resolved=""
        rc=0
        # 2>/dev/null: version probe failure checked immediately via $rc
        resolved=$("$cand" -c 'import os, sys; sys.exit(1) if sys.version_info < (3, 10) else print(os.path.realpath(sys.executable))' 2>/dev/null) || rc=$?
        if [ "$rc" -eq 0 ] && [ -n "$resolved" ] && [ -f "$resolved" ]; then
            printf '%s\n' "$resolved"
            return 0
        fi
    done
    return 1
}

PYTHON_EXE=""
if ! PYTHON_EXE=$(_resolve_python310); then
    write_error "claude hooks" "python 3.10+ required for hook registration" "no Python 3.10+ interpreter found on PATH"
    exit 1
fi
log_detail "Using Python 3.10+ interpreter: $PYTHON_EXE"

# --- Antigravity presence detection (PR #213 aitools-lib helpers) ---
# Never creates ~/.gemini/config and never touches config.json or mcp_config.json.
AGY_CONFIG_DIR="$(antigravity_config_dir)"
if antigravity_is_installed; then
    log "Antigravity detected (config dir: $(display_path "$AGY_CONFIG_DIR"))"
else
    log_detail "Antigravity not detected ($(display_path "$AGY_CONFIG_DIR"))"
fi

# Map harness ID to end-of-run summary tool name
_hook_tool_name() {
    case "$1" in
        claude-code) printf 'claude hooks' ;;
        *)           printf '%s hooks' "$1" ;;
    esac
}

# --- Invoke ~/.aitools/bin/register-hooks.py ---
REG_SUMMARY=""
# 2>/dev/null: mktemp failure is checked immediately on the next line
if ! REG_SUMMARY=$(mktemp 2>/dev/null); then REG_SUMMARY=""; fi
if [ -z "$REG_SUMMARY" ] || [ ! -f "$REG_SUMMARY" ]; then
    write_error "claude hooks" "hook registration failed" "cannot create temp file for registration summary"
    exit 1
fi

REG_ARGS=(
    "$REGISTER_SCRIPT"
    "--hooks-root" "$HOOKS_ROOT"
    "--python" "$PYTHON_EXE"
    "--harnesses" "$HARNESS_ARG"
    "--summary-file" "$REG_SUMMARY"
)
if [ "$DRY_RUN" = "true" ]; then REG_ARGS+=("--dry-run"); fi
if [ "$FORCE" = "true" ]; then REG_ARGS+=("--force"); fi

reg_rc=0
reg_out=$(AITOOLS_ANTIGRAVITY_CONFIG_DIR="$AGY_CONFIG_DIR" "$PYTHON_EXE" "${REG_ARGS[@]}" 2>&1) || reg_rc=$?

# Parse structured JSON summary via validated Python 3.10+ (zero node dependency)
PARSED_ROWS=""
parse_rc=0
PARSED_ROWS=$("$PYTHON_EXE" -c '
import json, sys

sep = "\x1f"
def clean(val):
    return str(val).replace("\r", " ").replace("\n", " ").replace(sep, " ").strip()

def tool_for_msg(msg):
    low = msg.lower()
    if low.startswith("antigravity:"):
        return "antigravity hooks"
    if low.startswith("cursor:"):
        return "cursor hooks"
    if low.startswith("opencode:"):
        return "opencode hooks"
    if low.startswith("grok-tui:"):
        return "grok-tui hooks"
    if low.startswith("codex:"):
        return "codex hooks"
    if low.startswith("gemini-cli:"):
        return "gemini-cli hooks"
    return "claude hooks"

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)
if not isinstance(data, dict):
    sys.exit(2)

dry = "1" if data.get("dry_run") else "0"
harnesses = data.get("harnesses") or {}
for hid, info in harnesses.items():
    if not isinstance(info, dict):
        continue
    status = clean(info.get("status") or "")
    cfg = clean(info.get("config_path") or "")
    print(sep.join(["HARNESS", clean(hid), status, cfg, dry]))

for name in (data.get("removed") or []):
    print(sep.join(["REMOVED", "claude hooks", clean(name), dry, ""]))

for act in (data.get("actions") or []):
    print(sep.join(["AUDIT", "claude hooks", clean(act), dry, ""]))

for uact in (data.get("user_actions") or []):
    print(sep.join(["USER_ACTION", "claude hooks", clean(uact), dry, ""]))

for warn in (data.get("warnings") or []):
    w = clean(warn)
    print(sep.join(["WARN", tool_for_msg(w), w, "", ""]))

for err in (data.get("errors") or []):
    e = clean(err)
    print(sep.join(["ERROR", tool_for_msg(e), e, "", ""]))
' "$REG_SUMMARY" 2>/dev/null) || parse_rc=$?

rm -f "$REG_SUMMARY"

if [ "$parse_rc" -ne 0 ]; then
    write_error "claude hooks" "hook registration failed (exit $reg_rc)" "$(error_reason "$reg_out" "$reg_rc")"
else
    _reg_error_count=0
    while IFS=$'\x1f' read -r rec_kind rec_a rec_b rec_c rec_d; do
        [ -n "$rec_kind" ] || continue
        case "$rec_kind" in
            HARNESS)
                _htool="$(_hook_tool_name "$rec_a")"
                _hdisp=""
                if [ -n "$rec_c" ]; then _hdisp="$(display_path "$rec_c")"; fi
                case "$rec_b" in
                    added|updated|verified)
                        if [ "$rec_d" = "1" ]; then
                            log "[DRY RUN] $rec_a hooks ($rec_b): $_hdisp"
                            write_summary OK "$_htool" "dry-run: $rec_b"
                        else
                            log_ok "$rec_a hooks $rec_b: $_hdisp"
                            write_summary OK "$_htool" "$rec_b"
                        fi ;;
                    skipped)
                        log "$rec_a hooks skipped${_hdisp:+ ($_hdisp)}"
                        write_summary OK "$_htool" "n/a (skipped)" ;;
                    error)
                        log_detail "register-hooks: $rec_a reported error status" ;;
                    *)
                        log_detail "register-hooks: $rec_a status=$rec_b" ;;
                esac ;;
            REMOVED)
                if [ "$rec_c" = "1" ]; then
                    log "[DRY RUN] Would back up and remove legacy hook: $rec_b"
                else
                    log_ok "Removed legacy hook: $rec_b"
                    write_summary DETAIL "claude hooks" "removed legacy: $rec_b"
                fi ;;
            AUDIT)
                log_detail "register-hooks: $rec_b" ;;
            USER_ACTION)
                write_summary ACTION "" "$rec_b" ;;
            WARN)
                write_warn "$rec_a" "$rec_b" ;;
            ERROR)
                write_error "$rec_a" "hook registration failed" "$rec_b"
                _reg_error_count=$((_reg_error_count + 1)) ;;
        esac
    done <<< "$PARSED_ROWS"

    if [ "$reg_rc" -ne 0 ] && [ "$_reg_error_count" -eq 0 ]; then
        write_error "claude hooks" "hook registration failed (exit $reg_rc)" "$(error_reason "$reg_out" "$reg_rc")"
    fi
fi

# --- Reverse discovery for unmanaged ~/.claude/hooks/*.sh ---
# Preserves user-created hooks and offers dotprofile adoption interactively.
# Skips dry-run, .bak.* backups, manifest retired/migrated/subprocess filenames,
# and hooks already present in <userRepoPath>/claude/hooks/.
if [ "$DRY_RUN" != "true" ] && [ -d "$HOME/.claude/hooks" ]; then
    # `|| true`: key is absent until 'aitools user init' runs; empty result handled below
    USER_REPO_PATH=$(read_config_key "$HOME/.aitools/config.json" "userRepoPath") || true
    DOTPROFILE_HOOKS=""
    if [ -n "$USER_REPO_PATH" ] && [ -d "$USER_REPO_PATH/claude/hooks" ]; then
        DOTPROFILE_HOOKS="$USER_REPO_PATH/claude/hooks"
    fi

    if [ -n "$USER_REPO_PATH" ]; then
        # Load retired, migrated_legacy, and subprocess script basenames from hooks-manifest.json
        MANAGED_NAMES=""
        _mn_rc=0
        # 2>/dev/null: manifest already validated; failure checked immediately via $_mn_rc
        MANAGED_NAMES=$("$PYTHON_EXE" -c '
import json, os, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    m = json.load(fh)
names = set()
for k in ("retired", "migrated_legacy"):
    for item in (m.get(k) or []):
        if isinstance(item, str) and item.strip():
            names.add(os.path.basename(item.strip()))
for h in (m.get("hooks") or []):
    if isinstance(h, dict):
        s = h.get("script")
        if isinstance(s, str) and s.strip():
            names.add(os.path.basename(s.strip()))
for n in sorted(names):
    print(n)
' "$MANIFEST_PATH" 2>/dev/null) || _mn_rc=$?
        if [ "$_mn_rc" -ne 0 ]; then
            log_detail "reverse-discovery: could not extract managed names from manifest (exit $_mn_rc)"
        fi

        _is_manifest_hook_name() {
            local candidate="$1" line
            while IFS= read -r line; do
                [ -n "$line" ] || continue
                if [ "$line" = "$candidate" ]; then return 0; fi
            done <<< "$MANAGED_NAMES"
            return 1
        }

        for hook_file in "$HOME/.claude/hooks"/*.sh; do
            [ -f "$hook_file" ] || continue
            hook_name=$(basename "$hook_file")

            case "$hook_name" in
                *.bak.*) continue ;;
            esac
            if _is_manifest_hook_name "$hook_name"; then
                continue
            fi
            if [ -n "$DOTPROFILE_HOOKS" ] && [ -f "$DOTPROFILE_HOOKS/$hook_name" ]; then
                continue
            fi

            log "Found user-created hook: $hook_name"
            # tty_interactive + read_menu_choice (incident #81, GitHub #29): a
            # non-terminal stdin never prompts. read_menu_choice prints the
            # prompt, lowercases the answer, logs it at detail, and re-asks on
            # an empty or unrecognised answer; only EOF takes [s]kip.
            if tty_interactive; then
                printf '\n  User-created hook detected: %s\n' "$hook_name" > /dev/tty
                printf '  [a]dopt to dotprofile  [s]kip\n' > /dev/tty
                choice=""
                read_menu_choice choice "a adopt s skip" "s" "skip" "adopt hook $hook_name" "  > "
                case "$choice" in
                    a|adopt)
                        _errors_before=$ERRORS
                        if ! adopt_managed_file --tool "claude hooks" "$hook_file" "$USER_REPO_PATH/claude/hooks/$hook_name"; then
                            if [ "$ERRORS" -eq "$_errors_before" ]; then
                                write_error "claude hooks" "adopt failed: $hook_name" "no file adopted"
                            fi
                        fi
                        ;;
                    s|skip)
                        log "Skipped adoption of $hook_name"
                        ;;
                    *)
                        write_warn "claude hooks" "unexpected answer \"$choice\" at adopt hook $hook_name -- adoption skipped"
                        ;;
                esac
            else
                log "Non-interactive: skipped adoption prompt for $hook_name"
            fi
        done
    fi
fi
# --- END hooks body (extracted by build-deploy) ---

# --- BEGIN exit (extracted by build-deploy) ---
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
# --- END exit (extracted by build-deploy) ---
