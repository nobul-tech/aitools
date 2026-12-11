#!/usr/bin/env bash
# setup-user-antigravity.sh -- Deploy the local aitools Antigravity plugin and shared skills (macOS/Linux)
# Safe to re-run -- checks each file and skill and skips what is already up to date.
# Platform: macOS/Linux. On Windows, use setup-user-antigravity.ps1.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Does three things (only when ~/.gemini/config exists -- never creates it):
#   1. Deploys plugin.json (MANAGED_NO_REVIEW=true: read-only internal manifest,
#      backup kept) and rules/aitools-bootstrap.md (diff review + adopt) from
#      ~/.aitools/antigravity/ (fallback: <repo>/shared/antigravity/) into
#      ~/.gemini/config/plugins/aitools/ via deploy_managed_file (backup, validation).
#   2. Logs an informational notice if enabled chrome-devtools-plugin is behind
#      scripts/vendored-skills.json (read-only).
#   3. Fans out ~/.aitools/skills/* into ~/.gemini/config/plugins/aitools/skills/
#      via fanout_harness_skills with a dynamic 3-state enabled-plugin collision guard
#      (reusing antigravity_enabled_plugin_info; excludes 'aitools' itself so overlapping
#      skills from enabled Marketplace plugins like chrome-devtools-plugin are skipped
#      while chrome-devtools-aitools and all non-overlapping skills always deploy).
#
# Managed:
#   ~/.gemini/config/plugins/aitools/plugin.json
#   ~/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md
#   ~/.gemini/config/plugins/aitools/skills/<name>/** (non-colliding harness skills)
# Preserved / untouched:
#   ~/.gemini/config/config.json (read-only inspection only; NEVER modified)
#   ~/.gemini/config/mcp_config.json (owned by setup-user-mcp.sh)
#   ~/.gemini/config/plugins/aitools/hooks.json (kept absent; hooks owned by setup-user-hooks)
#   All other plugins under ~/.gemini/config/plugins/ and any unmanaged files/skills.
#
# Usage: setup-user-antigravity.sh [--dry-run] [--force] [--help]

# --- BEGIN antigravity body (extracted by build-deploy) ---
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-user-antigravity"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use ${SCRIPT_NAME}.ps1 instead."
        exit 1 ;;
esac

# --- Flag parsing ---
DRY_RUN=false
FORCE=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        --force)   FORCE=true ;;
        --help|-h)
            perl -ne 'next if $. == 1; last unless /^#/; next if /^# --- (?:BEGIN|END) /; s/^# ?//; print' "${BASH_SOURCE[0]}"
            exit 0 ;;
        *)
            write_error "antigravity" "bad arguments" "unknown option: $arg (see --help)"
            exit 1 ;;
    esac
done
[ "${AITOOLS_DRY_RUN:-}" = "1" ] && DRY_RUN=true
[ "${AITOOLS_FORCE:-}" = "1" ] && FORCE=true
if [ "$FORCE" = "true" ]; then export AITOOLS_FORCE=1; fi
[ "$DRY_RUN" = "true" ] && log "[DRY RUN] Preview mode -- no files will be written"

# --- Presence guard: never create ~/.gemini/config on non-Antigravity machines ---
GEMINI_CONFIG_DIR="$(antigravity_config_dir)"
if [ ! -d "$GEMINI_CONFIG_DIR" ]; then
    log "Antigravity config directory not found ($(display_path "$GEMINI_CONFIG_DIR")) -- skipping (not installed)"
    write_summary OK "antigravity" "n/a (not installed)"
    exit 0
fi

REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
HARNESS_AGY_DIR="$HOME/.aitools/antigravity"
REPO_AGY_DIR="$REPO_DIR/shared/antigravity"
PLUGIN_DIR="$GEMINI_CONFIG_DIR/plugins/aitools"

if [ -d "$HARNESS_AGY_DIR" ]; then
    PAYLOAD_SRC="$HARNESS_AGY_DIR"
elif [ -d "$REPO_AGY_DIR" ]; then
    PAYLOAD_SRC="$REPO_AGY_DIR"
else
    PAYLOAD_SRC=""
fi

ADOPT_REPO=""
if [ -d "$REPO_DIR/shared/skills" ]; then
    ADOPT_REPO="$REPO_DIR"
fi

# =========================================================================
# Step 1: Deploy local plugin manifest and <2 KB always-on bootstrap rule
# =========================================================================
log "Step 1: Antigravity bootstrap plugin ($(display_path "$PLUGIN_DIR"))"

if [ -z "$PAYLOAD_SRC" ]; then
    write_error "antigravity plugin" "plugin payload not found" "neither $(display_path "$HARNESS_AGY_DIR") nor $(display_path "$REPO_AGY_DIR") exists -- run deploy-harness first"
else
    _ag_dir_ok=true
    if [ "$DRY_RUN" != "true" ]; then
        _ag_mk_err=""
        _ag_mk_rc=0
        _ag_mk_err=$(mkdir -p "$PLUGIN_DIR/rules" 2>&1) || _ag_mk_rc=$?
        if [ "$_ag_mk_rc" -ne 0 ] || [ ! -d "$PLUGIN_DIR/rules" ]; then
            write_error "antigravity plugin" "cannot create plugin directory" "$(error_reason "${_ag_mk_err:-$(display_path "$PLUGIN_DIR/rules") is not a directory}" "$_ag_mk_rc")"
            _ag_dir_ok=false
        fi
    fi

    if [ "$_ag_dir_ok" = "true" ]; then
        deploy_tracker_init
        _ag_errs_before=$ERRORS

        for _ag_rel in "plugin.json" "rules/aitools-bootstrap.md"; do
            _ag_src="$PAYLOAD_SRC/$_ag_rel"
            _ag_dest="$PLUGIN_DIR/$_ag_rel"
            _ag_adopt=""
            if [ -f "$REPO_AGY_DIR/$_ag_rel" ]; then
                _ag_adopt="$REPO_AGY_DIR/$_ag_rel"
            fi

            if [ ! -f "$_ag_src" ]; then
                write_error "antigravity plugin" "missing source: $_ag_rel" "$(display_path "$_ag_src") not found"
                deploy_tracker_record "failed" "antigravity plugin" "$_ag_rel"
                continue
            fi

            _ag_content=""
            _ag_rc=0
            # 2>/dev/null: failure checked immediately below; reason captured on error
            if ! _ag_content=$(cat "$_ag_src" 2>/dev/null); then
                _ag_err=$(cat "$_ag_src" 2>&1 >/dev/null) || _ag_rc=$?
                write_error "antigravity plugin" "cannot read $_ag_rel" "$(error_reason "${_ag_err:-cat failed}" "${_ag_rc:-1}")"
                deploy_tracker_record "failed" "antigravity plugin" "$_ag_rel"
                continue
            fi

            _ag_no_review=false
            if [ "$_ag_rel" = "plugin.json" ]; then
                _ag_no_review=true
            fi
            MANAGED_NO_REVIEW="$_ag_no_review" deploy_managed_file "$_ag_content" "$_ag_dest" "antigravity plugin" "$_ag_rel" "$_ag_adopt"
            _ag_res="$MANAGED_FILE_RESULT"
            case "$_ag_res" in
                created|updated|verified|"accept & adopt"|skipped|failed) ;;
                *)
                    write_error "antigravity plugin" "unexpected deploy result for $_ag_rel" "$_ag_res"
                    _ag_res="failed" ;;
            esac

            # Post-write validation on live runs
            if [ "$DRY_RUN" != "true" ] && [ -f "$_ag_dest" ]; then
                case "$_ag_res" in
                    created|updated|verified|"accept & adopt")
                        if [ ! -s "$_ag_dest" ]; then
                            write_error "antigravity plugin" "validation failed: $_ag_rel" "$(display_path "$_ag_dest") is empty after deploy"
                            _ag_res="failed"
                        elif [ "$_ag_rel" = "plugin.json" ]; then
                            if command -v node >/dev/null 2>&1; then
                                _ag_vout=""
                                _ag_vrc=0
                                _ag_vout=$(node -e '
const fs = require("fs");
const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8").replace(/^\uFEFF/, ""));
if (!d || typeof d !== "object" || Array.isArray(d)) { console.error("not a JSON object"); process.exit(1); }
if (typeof d.name !== "string" || !d.name.trim()) { console.error("missing string name"); process.exit(1); }
' "$_ag_dest" 2>&1) || _ag_vrc=$?
                                if [ "$_ag_vrc" -ne 0 ]; then
                                    write_error "antigravity plugin" "validation failed: plugin.json" "$(error_reason "$_ag_vout" "$_ag_vrc")"
                                    _ag_res="failed"
                                fi
                            elif command -v python3 >/dev/null 2>&1; then
                                _ag_vout=""
                                _ag_vrc=0
                                _ag_vout=$(python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8-sig") as f:
    d = json.load(f)
if not isinstance(d, dict) or not isinstance(d.get("name"), str) or not d["name"].strip():
    sys.stderr.write("invalid plugin.json: missing string name\n")
    sys.exit(1)
' "$_ag_dest" 2>&1) || _ag_vrc=$?
                                if [ "$_ag_vrc" -ne 0 ]; then
                                    write_error "antigravity plugin" "validation failed: plugin.json" "$(error_reason "$_ag_vout" "$_ag_vrc")"
                                    _ag_res="failed"
                                fi
                            fi
                        elif [ "$_ag_rel" = "rules/aitools-bootstrap.md" ]; then
                            _ag_first=""
                            # read may exit 1 on a 1-line file without trailing newline; _ag_first is checked below
                            IFS= read -r _ag_first < "$_ag_dest" || true
                            _ag_bytes=$(wc -c < "$_ag_dest" | tr -d ' ')
                            case "$_ag_first" in
                                ---*) ;;
                                *)
                                    write_error "antigravity plugin" "validation failed: $_ag_rel" "missing YAML frontmatter (trigger: always_on)"
                                    _ag_res="failed" ;;
                            esac
                            if [ "$_ag_res" != "failed" ] && [ "${_ag_bytes:-0}" -ge 2048 ]; then
                                write_error "antigravity plugin" "validation failed: $_ag_rel" "size ${_ag_bytes} bytes exceeds 2048-byte budget"
                                _ag_res="failed"
                            fi
                        fi ;;
                esac
            fi

            deploy_tracker_record "$_ag_res" "antigravity plugin" "$_ag_rel"
        done

        if [ "$DRY_RUN" = "true" ]; then
            if [ "$_DT_FAILED" -gt 0 ]; then
                write_summary OK "antigravity plugin" "dry run (no files written), $_DT_FAILED failed"
            else
                write_summary OK "antigravity plugin" "dry run (no files written)"
            fi
        else
            deploy_tracker_summary "antigravity plugin"
            if [ "$_DT_FAILED" -eq 0 ] && [ "$ERRORS" -eq "$_ag_errs_before" ]; then
                log_ok "Antigravity plugin: $DEPLOY_TRACKER_TEXT in $(display_path "$PLUGIN_DIR")"
            else
                log "Antigravity plugin: $DEPLOY_TRACKER_TEXT in $(display_path "$PLUGIN_DIR")"
            fi
        fi
    fi
fi

# =========================================================================
# Step 2: Informational check for lagging enabled chrome-devtools-plugin
# =========================================================================
_ag_vendored="$SCRIPT_DIR/vendored-skills.json"
if [ -f "$_ag_vendored" ]; then
    antigravity_check_plugin_version_lag "$GEMINI_CONFIG_DIR" "$_ag_vendored"
fi

# =========================================================================
# Step 3: Fan out shared skills with dynamic 3-state enabled-plugin guard
# =========================================================================
log "Step 3: Antigravity skills fan-out ($(display_path "$PLUGIN_DIR/skills"))"

if antigravity_enabled_plugin_info "$GEMINI_CONFIG_DIR" "aitools"; then
    fanout_harness_skills "antigravity skills" "$PLUGIN_DIR/skills" "$ADOPT_REPO" "" "$AITLIB_AGY_PLUGIN_SKILLS"
else
    write_error "antigravity skills" "plugin collision check failed" "could not inspect enabled Antigravity plugins in $(display_path "$GEMINI_CONFIG_DIR") (is Node.js on PATH?)"
fi
# --- END antigravity body (extracted by build-deploy) ---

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
