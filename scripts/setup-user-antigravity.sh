#!/usr/bin/env bash
# setup-user-antigravity.sh -- Deploy native Antigravity AGENTS.md, always_on rules,
# and anchored skills.json collision guard (macOS/Linux; Option AGY-Direct)
# Safe to re-run -- checks each file and skips what is already up to date.
# Platform: macOS/Linux. On Windows, use setup-user-antigravity.ps1.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Does five things (only when ~/.gemini/config exists -- never creates it):
#   1. Cleans up legacy ~/.gemini/config/plugins/aitools/ when identifiable as
#      the retiring aitools plugin (plugin.json name=aitools or rules/aitools-bootstrap.md),
#      backing it up OUTSIDE plugins/ to ~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/
#      (verified copy) before removal; unrecognized directories are kept with WARN + ACTION.
#   2. Deploys ~/.gemini/config/AGENTS.md from ~/.aitools/instructions/USER.md
#      (RFI e7bd-15: no standalone IDE duplicate, no YAML frontmatter, < 24,000 B).
#   3. Fans out ~/.aitools/rules/*.md -> ~/.gemini/config/rules/*.md via
#      antigravity_rule_from_md (trigger: always_on, no adopt-back, < 24,000 B/file),
#      retires manifest-retired fan-out rules with verified backups OUTSIDE rules/
#      (~/.aitools/backups/antigravity-rules/<name>.bak.<UTC>), preserves unmanaged user rules,
#      and runs aggregate budget check (AGENTS.md + deployed rules <= 60,000 B advisory).
#   4. Logs an informational notice if enabled chrome-devtools-plugin is behind
#      scripts/vendored-skills.json (read-only).
#   5. Reconciles ~/.gemini/config/skills.json "exclude" with anchored
#      "/.agents/skills/<skill-name>" entries for skills owned by enabled non-aitools
#      plugins (3-state read-only config.json.plugins guard; POSIX python3 fallback when
#      node is absent; omits "entries" per RFI e7bd-15; preserves user keys & custom excludes).
#
# Managed:
#   ~/.gemini/config/AGENTS.md (from ~/.aitools/instructions/USER.md)
#   ~/.gemini/config/rules/*.md (converted from ~/.aitools/rules/*.md with trigger: always_on)
#   ~/.gemini/config/skills.json managed fields: managed "/.agents/skills/<name>" items in exclude
# Preserved / untouched:
#   ~/.gemini/config/config.json (read-only inspection only; NEVER modified)
#   ~/.gemini/config/mcp_config.json (owned by setup-user-mcp.sh)
#   ~/.gemini/config/hooks.json (owned by setup-user-hooks.sh)
#   ~/.gemini/config/skills.json: user-authored exclude items, entries, inherits, and all other keys
#   All unmanaged user rules under ~/.gemini/config/rules/ and all other plugins.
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

AGY_WORK=""
_ag_mk_rc=0
AGY_WORK=$(mktemp -d 2>&1) || _ag_mk_rc=$?
if [ "$_ag_mk_rc" -ne 0 ] || [ ! -d "$AGY_WORK" ]; then
    write_error "antigravity" "no work directory" "$(error_reason "$AGY_WORK" "${_ag_mk_rc:-1}")"
    exit 1
fi
_agy_cleanup_work() { rm -rf "$AGY_WORK"; }
trap _agy_cleanup_work EXIT

# Helper: check if JSON file $1 is a retiring aitools plugin manifest (name === "aitools").
# Uses node if on PATH, else python3 fallback. Returns 0 when match, 1 otherwise.
_agy_is_retiring_plugin_json() {
    local pj="$1"
    [ -f "$pj" ] || return 1
    if command -v node >/dev/null 2>&1; then
        # 2>/dev/null: parse failure returns non-zero -> treated as unrecognized plugin
        node -e '
const fs = require("fs");
const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8").replace(/^\uFEFF/, ""));
process.exit(d && typeof d === "object" && !Array.isArray(d) && d.name === "aitools" ? 0 : 1);
' "$pj" 2>/dev/null && return 0
        return 1
    elif command -v python3 >/dev/null 2>&1; then
        # 2>/dev/null: parse failure returns non-zero -> treated as unrecognized plugin
        python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8-sig") as f:
    d = json.load(f)
sys.exit(0 if isinstance(d, dict) and d.get("name") == "aitools" else 1)
' "$pj" 2>/dev/null && return 0
        return 1
    fi
    return 1
}

# Helper: exit 0 when file $1 starts with YAML frontmatter (optional UTF-8 BOM +
# "---" followed by horizontal whitespace and LF/CRLF/EOF), exit 1 when not,
# exit 2 when unreadable (reason on stderr).
_agy_has_yaml_frontmatter() {
    perl -e '
        use strict; use warnings;
        my $f = shift @ARGV;
        my $fh;
        if (!defined $f || $f eq "" || !open $fh, "<:raw", $f) {
            print STDERR "cannot read " . (defined $f ? $f : "") . ": $!\n";
            exit 2;
        }
        local $/; my $t = <$fh>; close $fh; $t = "" unless defined $t;
        exit(($t =~ /\A(?:\xEF\xBB\xBF)?---[ \t]*(?:\r?\n|\z)/) ? 0 : 1);
    ' -- "$1"
}

# Helper: exit 0 when deployed rule file $1 starts with leading YAML frontmatter
# "---\ntrigger: always_on\n---" (LF or CRLF, optional UTF-8 BOM), exit 1 when not,
# exit 2 when unreadable (reason on stderr).
_agy_rule_has_always_on() {
    perl -e '
        use strict; use warnings;
        my $f = shift @ARGV;
        my $fh;
        if (!defined $f || $f eq "" || !open $fh, "<:raw", $f) {
            print STDERR "cannot read " . (defined $f ? $f : "") . ": $!\n";
            exit 2;
        }
        local $/; my $t = <$fh>; close $fh; $t = "" unless defined $t;
        exit(($t =~ /\A(?:\xEF\xBB\xBF)?---[ \t]*\r?\ntrigger:[ \t]*always_on[ \t]*\r?\n---[ \t]*(?:\r?\n|\z)/) ? 0 : 1);
    ' -- "$1"
}

# =========================================================================
# Step 1: Clean legacy ~/.gemini/config/plugins/aitools/ (backup OUTSIDE plugins/)
# =========================================================================
LEGACY_PLUGIN_DIR="$GEMINI_CONFIG_DIR/plugins/aitools"
AGY_BACKUPS_ROOT="$HOME/.aitools/backups"
if [ -L "$LEGACY_PLUGIN_DIR" ]; then
    write_action "antigravity" "kept symlink $(display_path "$LEGACY_PLUGIN_DIR") (not the retiring aitools plugin)" "Inspect $(display_path "$LEGACY_PLUGIN_DIR") -- remove manually if obsolete"
elif [ -d "$LEGACY_PLUGIN_DIR" ]; then
    log "Step 1: Legacy Antigravity plugin cleanup ($(display_path "$LEGACY_PLUGIN_DIR"))"
    _ag_is_legacy=false
    if [ -f "$LEGACY_PLUGIN_DIR/rules/aitools-bootstrap.md" ]; then
        _ag_is_legacy=true
    elif _agy_is_retiring_plugin_json "$LEGACY_PLUGIN_DIR/plugin.json"; then
        _ag_is_legacy=true
    fi
    if [ "$_ag_is_legacy" != "true" ]; then
        write_action "antigravity" "kept unrecognized directory $(display_path "$LEGACY_PLUGIN_DIR") (not the retiring aitools plugin)" "Inspect $(display_path "$LEGACY_PLUGIN_DIR") -- left intact because it is not the retiring aitools plugin"
    elif [ "$DRY_RUN" = "true" ]; then
        log "[DRY RUN] Would back up $(display_path "$LEGACY_PLUGIN_DIR") to $(display_path "$AGY_BACKUPS_ROOT") and remove it"
    else
        _ag_mk_rc=0
        _ag_mk_out=$(mkdir -p "$AGY_BACKUPS_ROOT" 2>&1) || _ag_mk_rc=$?
        if [ "$_ag_mk_rc" -ne 0 ] || [ ! -d "$AGY_BACKUPS_ROOT" ]; then
            write_error "antigravity" "legacy plugin cleanup failed" "cannot create $(display_path "$AGY_BACKUPS_ROOT"): $(error_reason "$_ag_mk_out" "${_ag_mk_rc:-1}")"
        else
            _ag_ts=$(date -u +%Y-%m-%dT%H%M%SZ)
            _ag_bak="$AGY_BACKUPS_ROOT/antigravity-plugin-aitools.bak.$_ag_ts"
            _ag_bn=1
            while [ -e "$_ag_bak" ] || [ -L "$_ag_bak" ]; do
                _ag_bn=$((_ag_bn + 1))
                _ag_bak="$AGY_BACKUPS_ROOT/antigravity-plugin-aitools.bak.${_ag_ts}-${_ag_bn}"
            done
            _ag_cp_rc=0
            cp -R "$LEGACY_PLUGIN_DIR" "$_ag_bak" > "$AGY_WORK/legacy-cp.err" 2>&1 || _ag_cp_rc=$?
            if [ "$_ag_cp_rc" -ne 0 ]; then
                write_error "antigravity" "legacy plugin cleanup failed" "backup failed: $(error_reason "$(cat "$AGY_WORK/legacy-cp.err")" "$_ag_cp_rc") -- $(display_path "$LEGACY_PLUGIN_DIR") not removed"
                if [ -e "$_ag_bak" ]; then
                    # 2>/dev/null: best-effort cleanup of partial backup; original left intact
                    chmod -R u+w "$_ag_bak" 2>/dev/null || true
                    rm -rf "$_ag_bak" 2>/dev/null || true
                fi
            elif ! diff -r -q "$LEGACY_PLUGIN_DIR" "$_ag_bak" > "$AGY_WORK/legacy-diff.err" 2>&1; then
                while IFS= read -r _ag_dl; do log_detail "legacy backup diff: $_ag_dl"; done < "$AGY_WORK/legacy-diff.err"
                write_error "antigravity" "legacy plugin cleanup failed" "backup $(display_path "$_ag_bak") differs from $(display_path "$LEGACY_PLUGIN_DIR") -- not removed"
                # 2>/dev/null: best-effort cleanup of unverified backup; original left intact
                chmod -R u+w "$_ag_bak" 2>/dev/null || true
                rm -rf "$_ag_bak" 2>/dev/null || true
            else
                _ag_rm_rc=0
                _ag_rm_out=$(rm -rf "$LEGACY_PLUGIN_DIR" 2>&1) || _ag_rm_rc=$?
                if [ "$_ag_rm_rc" -ne 0 ] || [ -e "$LEGACY_PLUGIN_DIR" ]; then
                    write_error "antigravity" "legacy plugin cleanup failed" "$(error_reason "${_ag_rm_out:-$(display_path "$LEGACY_PLUGIN_DIR") still exists after rm}" "${_ag_rm_rc:-1}")"
                else
                    log_ok "Removed legacy $(display_path "$LEGACY_PLUGIN_DIR") (backup: $(display_path "$_ag_bak"))"
                    write_summary DETAIL "antigravity" "removed legacy plugins/aitools"
                    # Prune old backups keeping newest 5
                    _ag_old_list=""
                    if _ag_old_list=$(perl -e '
                        my ($dir, $keep) = @ARGV;
                        opendir my $d, $dir or exit 0;
                        my @b = sort grep { /\Aantigravity-plugin-aitools\.bak\.\d{4}-\d\d-\d\dT\d{6}Z(?:-\d+)?\z/ && -d "$dir/$_" && !-l "$dir/$_" } readdir $d;
                        closedir $d;
                        print "$_\n" for @b[0 .. $#b - $keep];
                    ' "$AGY_BACKUPS_ROOT" 5); then
                        while IFS= read -r _ag_old; do
                            [ -n "$_ag_old" ] || continue
                            if ! rm -rf "$AGY_BACKUPS_ROOT/$_ag_old"; then
                                write_warn "antigravity" "cannot prune old backup $(display_path "$AGY_BACKUPS_ROOT/$_ag_old")"
                            fi
                        done <<< "$_ag_old_list"
                    fi
                fi
            fi
        fi
    fi
elif [ -e "$LEGACY_PLUGIN_DIR" ]; then
    write_action "antigravity" "kept non-directory $(display_path "$LEGACY_PLUGIN_DIR")" "Inspect $(display_path "$LEGACY_PLUGIN_DIR") -- remove manually if obsolete"
fi

# =========================================================================
# Step 2: Deploy ~/.gemini/config/AGENTS.md (from ~/.aitools/instructions/USER.md)
# =========================================================================
USER_MD_SRC="$HOME/.aitools/instructions/USER.md"
AGENTS_DEST="$GEMINI_CONFIG_DIR/AGENTS.md"
AGY_AGENTS_BYTES=0
log "Step 2: Antigravity user instructions ($(display_path "$AGENTS_DEST"))"

if [ ! -f "$USER_MD_SRC" ]; then
    log "No staged user instructions at $(display_path "$USER_MD_SRC") -- skipping AGENTS.md"
    write_summary OK "antigravity agents" "n/a (no staged instructions)"
else
    deploy_tracker_init
    _ag_a_errs_before=$ERRORS
    _ag_a_pre_rc=0
    antigravity_rule_check_bytes "$USER_MD_SRC" > /dev/null || _ag_a_pre_rc=$?
    if [ "$_ag_a_pre_rc" -ne 0 ]; then
        write_error "antigravity agents" "validation failed: AGENTS.md" "$AITLIB_AGY_RULE_REASON"
        deploy_tracker_record "failed" "antigravity agents" "AGENTS.md"
    else
        _ag_a_pre_bytes="$AITLIB_AGY_RULE_BYTES"
        _ag_a_fm_rc=0
        _ag_a_fm_err=$(_agy_has_yaml_frontmatter "$USER_MD_SRC" 2>&1) || _ag_a_fm_rc=$?
        if [ "$_ag_a_fm_rc" -eq 0 ]; then
            write_error "antigravity agents" "validation failed: AGENTS.md" "YAML frontmatter is not allowed in AGENTS.md"
            deploy_tracker_record "failed" "antigravity agents" "AGENTS.md"
        elif [ "$_ag_a_fm_rc" -ne 1 ]; then
            write_error "antigravity agents" "validation failed: AGENTS.md" "$(error_reason "$_ag_a_fm_err" "$_ag_a_fm_rc")"
            deploy_tracker_record "failed" "antigravity agents" "AGENTS.md"
        else
            _ag_a_content=""
            _ag_a_rc=0
            _ag_a_content=$(cat "$USER_MD_SRC" 2> "$AGY_WORK/user-md.err") || _ag_a_rc=$?
            if [ "$_ag_a_rc" -ne 0 ]; then
                write_error "antigravity agents" "cannot read USER.md" "$(error_reason "$(cat "$AGY_WORK/user-md.err")" "$_ag_a_rc")"
                deploy_tracker_record "failed" "antigravity agents" "AGENTS.md"
            else
                _ag_a_had_existing=false
                if [ "$DRY_RUN" != "true" ] && [ -f "$AGENTS_DEST" ]; then
                    _ag_a_had_existing=true
                    _ag_a_orig_rc=0
                    _ag_a_orig_out=$(cp "$AGENTS_DEST" "$AGY_WORK/agents.md.orig" 2>&1) || _ag_a_orig_rc=$?
                    if [ "$_ag_a_orig_rc" -ne 0 ]; then
                        log_warn "Could not stage rollback copy of $(display_path "$AGENTS_DEST"): $(error_reason "$_ag_a_orig_out" "$_ag_a_orig_rc")"
                    fi
                fi
                deploy_managed_file "$_ag_a_content" "$AGENTS_DEST" "antigravity agents" "AGENTS.md" ""
                _ag_a_res="$MANAGED_FILE_RESULT"
                case "$_ag_a_res" in
                    created|updated|verified|skipped|failed) ;;
                    "accept & adopt")
                        write_error "antigravity agents" "failed: AGENTS.md" "unexpected accept & adopt (no adopt target)"
                        _ag_a_res="failed" ;;
                    *)
                        write_error "antigravity agents" "unexpected deploy result for AGENTS.md" "$_ag_a_res"
                        _ag_a_res="failed" ;;
                esac

                if [ "$DRY_RUN" = "true" ]; then
                    AGY_AGENTS_BYTES="$_ag_a_pre_bytes"
                else
                    case "$_ag_a_res" in
                        created|updated|verified)
                            _ag_a_post_rc=0
                            antigravity_rule_check_bytes "$AGENTS_DEST" > /dev/null || _ag_a_post_rc=$?
                            if [ "$_ag_a_post_rc" -ne 0 ]; then
                                write_error "antigravity agents" "validation failed: AGENTS.md" "$AITLIB_AGY_RULE_REASON"
                                _ag_a_res="failed"
                            else
                                _ag_a_post_bytes="$AITLIB_AGY_RULE_BYTES"
                                _ag_a_pfm_rc=0
                                _ag_a_pfm_err=$(_agy_has_yaml_frontmatter "$AGENTS_DEST" 2>&1) || _ag_a_pfm_rc=$?
                                if [ "$_ag_a_pfm_rc" -eq 0 ]; then
                                    write_error "antigravity agents" "validation failed: AGENTS.md" "YAML frontmatter is not allowed in AGENTS.md"
                                    if [ "$_ag_a_res" = "updated" ] && [ "$_ag_a_had_existing" = "true" ] && [ -f "$AGY_WORK/agents.md.orig" ]; then
                                        _ag_rb_out=$(cp "$AGY_WORK/agents.md.orig" "$AGENTS_DEST" 2>&1) || log_warn "Rollback of $(display_path "$AGENTS_DEST") failed: $_ag_rb_out"
                                    elif [ "$_ag_a_res" = "created" ]; then
                                        _ag_rb_out=$(rm -f "$AGENTS_DEST" 2>&1) || log_warn "Cleanup of invalid $(display_path "$AGENTS_DEST") failed: $_ag_rb_out"
                                    fi
                                    _ag_a_res="failed"
                                elif [ "$_ag_a_pfm_rc" -ne 1 ]; then
                                    write_error "antigravity agents" "validation failed: AGENTS.md" "$(error_reason "$_ag_a_pfm_err" "$_ag_a_pfm_rc")"
                                    _ag_a_res="failed"
                                else
                                    AGY_AGENTS_BYTES="$_ag_a_post_bytes"
                                fi
                            fi ;;
                        skipped)
                            if [ -f "$AGENTS_DEST" ]; then
                                _ag_skip_rc=0
                                antigravity_rule_check_bytes "$AGENTS_DEST" > /dev/null || _ag_skip_rc=$?
                                if [ "${AITLIB_AGY_RULE_BYTES:-0}" -gt 0 ]; then
                                    AGY_AGENTS_BYTES="$AITLIB_AGY_RULE_BYTES"
                                fi
                            fi ;;
                    esac
                fi
                deploy_tracker_record "$_ag_a_res" "antigravity agents" "AGENTS.md"
            fi
        fi
    fi

    if [ "$DRY_RUN" = "true" ]; then
        write_summary OK "antigravity agents" "dry run (no files written)"
    else
        deploy_tracker_summary "antigravity agents"
        if [ "$_DT_FAILED" -eq 0 ] && [ "$ERRORS" -eq "$_ag_a_errs_before" ]; then
            log_ok "Antigravity agents: $DEPLOY_TRACKER_TEXT ($(display_path "$AGENTS_DEST"))"
        else
            log "Antigravity agents: $DEPLOY_TRACKER_TEXT ($(display_path "$AGENTS_DEST"))"
        fi
    fi
fi

# =========================================================================
# Step 3: Fan out ~/.aitools/rules/*.md -> ~/.gemini/config/rules/*.md
# =========================================================================
HARNESS_RULES_DIR="$HOME/.aitools/rules"
AGY_RULES_DIR="$GEMINI_CONFIG_DIR/rules"
AGY_RULES_MANIFEST="$HARNESS_RULES_DIR/.aitools-rules-manifest"
AGY_RULES_BAK_DIR="$AGY_BACKUPS_ROOT/antigravity-rules"
AGY_TOTAL_BYTES="$AGY_AGENTS_BYTES"
log "Step 3: Antigravity user rules ($(display_path "$AGY_RULES_DIR"))"

AGY_TAB=$(printf '\t')
AGY_RULES_GO=true
AGY_MANIFEST_FAILED=false
AGY_RULES_NEED_REBUILD=false
AGY_RETIRED_NAMES=""
AGY_RETIRED_LC=""
AGY_LISTED_NAMES=""
AGY_RULES_REBUILD_HINT="Run aitools to rebuild ~/.aitools/rules and its manifest"

if [ ! -d "$HARNESS_RULES_DIR" ]; then
    log "No harness rules at $(display_path "$HARNESS_RULES_DIR") -- skipping"
    write_summary OK "antigravity rules" "n/a (no harness rules)"
    AGY_RULES_GO=false
fi

if [ "$AGY_RULES_GO" = "true" ]; then
    if [ ! -e "$AGY_RULES_MANIFEST" ] && [ ! -L "$AGY_RULES_MANIFEST" ]; then
        log "No rules manifest at $(display_path "$AGY_RULES_MANIFEST") -- every rule fanned out, none removed"
    else
        _ag_m_out=""
        _ag_m_rc=0
        _ag_m_out=$(read_rules_manifest "$AGY_RULES_MANIFEST" 2>&1) || _ag_m_rc=$?
        if [ "$_ag_m_rc" -ne 0 ]; then
            write_error "antigravity rules" "cannot read rules manifest" "$(error_reason "$_ag_m_out" "$_ag_m_rc")"
            log "every rule fanned out, none removed"
            AGY_MANIFEST_FAILED=true
        elif [ "$_ag_m_out" = "header-bad" ]; then
            log_detail "rules manifest $(display_path "$AGY_RULES_MANIFEST"): the first line is not \"$RULES_MANIFEST_HEADER\""
            write_action "antigravity rules" "bad rules manifest header -- run: aitools (every rule fanned out, none removed)" "$AGY_RULES_REBUILD_HINT"
        else
            while IFS= read -r _ag_ml; do
                [ -n "$_ag_ml" ] || continue
                case "$_ag_ml" in
                    "invalid$AGY_TAB"*)
                        AGY_RULES_NEED_REBUILD=true
                        write_warn "antigravity rules" "rules manifest line ignored: ${_ag_ml#invalid"$AGY_TAB"} -- run: aitools" ;;
                    "rule$AGY_TAB"*)
                        _ag_mrest="${_ag_ml#rule"$AGY_TAB"}"
                        _ag_mname="${_ag_mrest%%"$AGY_TAB"*}"
                        _ag_msrc="${_ag_mrest#*"$AGY_TAB"}"
                        if [ "$_ag_msrc" = "retired" ]; then
                            AGY_RETIRED_NAMES="${AGY_RETIRED_NAMES}${_ag_mname}${AGY_TAB}${_ag_msrc}
"
                            AGY_RETIRED_LC="${AGY_RETIRED_LC}$(lower_name "$_ag_mname")
"
                        else
                            AGY_LISTED_NAMES="${AGY_LISTED_NAMES}${_ag_mname}
"
                        fi ;;
                esac
            done <<< "$_ag_m_out"
        fi
    fi
fi

AGY_RULE_SOURCES=""
AGY_RULE_BROKEN=""
AGY_FOUND_LC=""
if [ "$AGY_RULES_GO" = "true" ]; then
    for _ag_rsrc in "$HARNESS_RULES_DIR"/*; do
        if [ ! -e "$_ag_rsrc" ] && [ ! -L "$_ag_rsrc" ]; then
            continue
        fi
        _ag_rbase=$(basename "$_ag_rsrc")
        case "$(rule_name_kind "$_ag_rbase")" in
            rule) ;;
            backup|hidden) continue ;;
            *) log "Ignoring non-rule file in harness rules: $_ag_rbase (only *.md is fanned out)"
               continue ;;
        esac
        _ag_rlc=$(lower_name "$_ag_rbase")
        if in_list "$_ag_rlc" "$AGY_RETIRED_LC"; then
            log "Not fanned out: $_ag_rbase (retired in the rules manifest)"
            continue
        fi
        AGY_FOUND_LC="${AGY_FOUND_LC}${_ag_rlc}
"
        if [ -L "$_ag_rsrc" ] && [ ! -e "$_ag_rsrc" ]; then
            AGY_RULE_BROKEN="${AGY_RULE_BROKEN}${_ag_rbase}
"
            continue
        fi
        if [ ! -f "$_ag_rsrc" ]; then
            log "Ignoring non-file in harness rules: $_ag_rbase"
            continue
        fi
        AGY_RULE_SOURCES="${AGY_RULE_SOURCES}${_ag_rsrc}
"
    done

    if [ -n "$AGY_RULE_SOURCES" ]; then
        if _ag_sorted=$(printf '%s' "$AGY_RULE_SOURCES" | LC_ALL=C sort); then
            AGY_RULE_SOURCES="${_ag_sorted}
"
        else
            write_warn "antigravity rules" "could not sort harness rules (sort failed): deploying in directory order"
        fi
    fi
    if [ -n "$AGY_RULE_BROKEN" ]; then
        if _ag_sorted=$(printf '%s' "$AGY_RULE_BROKEN" | LC_ALL=C sort); then
            AGY_RULE_BROKEN="${_ag_sorted}
"
        else
            write_warn "antigravity rules" "could not sort dangling harness rules (sort failed): reporting in directory order"
        fi
    fi

    while IFS= read -r _ag_mname; do
        [ -n "$_ag_mname" ] || continue
        if ! in_list "$(lower_name "$_ag_mname")" "$AGY_FOUND_LC"; then
            AGY_RULES_NEED_REBUILD=true
            write_warn "antigravity rules" "not fanned out: $_ag_mname is in the rules manifest but not in $(display_path "$HARNESS_RULES_DIR") -- run: aitools"
        fi
    done <<< "$AGY_LISTED_NAMES"
    if [ "$AGY_RULES_NEED_REBUILD" = "true" ]; then
        write_summary ACTION "" "$AGY_RULES_REBUILD_HINT"
    fi

    if [ -z "$AGY_RULE_SOURCES" ] && [ -z "$AGY_RULE_BROKEN" ] && [ -z "$AGY_RETIRED_NAMES" ]; then
        log "No rules in $(display_path "$HARNESS_RULES_DIR") -- skipping"
        if [ "$AGY_MANIFEST_FAILED" != "true" ]; then
            write_summary OK "antigravity rules" "n/a (no harness rules)"
        fi
        AGY_RULES_GO=false
    elif [ "$DRY_RUN" = "true" ]; then
        if { [ -e "$AGY_RULES_DIR" ] || [ -L "$AGY_RULES_DIR" ]; } && [ ! -d "$AGY_RULES_DIR" ]; then
            write_error "antigravity rules" "cannot create rules dir" "$(display_path "$AGY_RULES_DIR") is not a directory (dry run)"
            AGY_RULES_GO=false
        fi
    else
        _ag_mk_out=""
        _ag_mk_rc=0
        _ag_mk_out=$(mkdir -p "$AGY_RULES_DIR" 2>&1) || _ag_mk_rc=$?
        if [ "$_ag_mk_rc" -ne 0 ] || [ ! -d "$AGY_RULES_DIR" ]; then
            write_error "antigravity rules" "cannot create rules dir" "$(error_reason "${_ag_mk_out:-$(display_path "$AGY_RULES_DIR") is not a directory}" "$_ag_mk_rc")"
            AGY_RULES_GO=false
        fi
    fi
fi

if [ "$AGY_RULES_GO" = "true" ]; then
    deploy_tracker_init
    _ag_r_errs_before=$ERRORS
    if [ "$AGY_MANIFEST_FAILED" = "true" ]; then
        deploy_tracker_record "failed" "antigravity rules" ".aitools-rules-manifest"
    fi
    while IFS= read -r _ag_broken; do
        [ -n "$_ag_broken" ] || continue
        write_error "antigravity rules" "failed: $_ag_broken" "dangling symlink in $(display_path "$HARNESS_RULES_DIR")"
        deploy_tracker_record "failed" "antigravity rules" "$_ag_broken"
    done <<< "$AGY_RULE_BROKEN"

    AGY_RULE_DESTS=""
    AGY_RULE_DESTS_LC=""
    _ag_conv_tmp="$AGY_WORK/converted-rule.md"
    _ag_conv_err="$AGY_WORK/converted-rule.err"

    while IFS= read -r _ag_rsrc <&3; do
        [ -n "$_ag_rsrc" ] || continue
        _ag_rbase=$(basename "$_ag_rsrc")
        _ag_dest_name="$_ag_rbase"
        _ag_dest_lc=$(lower_name "$_ag_dest_name")
        if in_list "$_ag_dest_lc" "$AGY_RULE_DESTS_LC"; then
            write_error "antigravity rules" "failed: $_ag_rbase" "$_ag_dest_name was already deployed from a harness rule whose name differs only in case"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_rbase"
            continue
        fi
        AGY_RULE_DESTS="${AGY_RULE_DESTS}${_ag_dest_name}
"
        AGY_RULE_DESTS_LC="${AGY_RULE_DESTS_LC}${_ag_dest_lc}
"

        if [ ! -r "$_ag_rsrc" ]; then
            write_error "antigravity rules" "failed: $_ag_rbase" "cannot read $(display_path "$_ag_rsrc"): permission denied"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_dest_name"
            continue
        fi

        _ag_conv_rc=0
        antigravity_rule_from_md "$_ag_rsrc" "$_ag_rbase" > "$_ag_conv_tmp" 2> "$_ag_conv_err" || _ag_conv_rc=$?
        if [ "$_ag_conv_rc" -ne 0 ]; then
            write_error "antigravity rules" "failed: $_ag_rbase" "$(error_reason "$(cat "$_ag_conv_err")" "$_ag_conv_rc")"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_dest_name"
            continue
        fi

        _ag_sz_rc=0
        antigravity_rule_check_bytes "$_ag_conv_tmp" > /dev/null || _ag_sz_rc=$?
        if [ "$_ag_sz_rc" -ne 0 ]; then
            write_error "antigravity rules" "failed: $_ag_dest_name" "$AITLIB_AGY_RULE_REASON"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_dest_name"
            continue
        fi
        _ag_pre_bytes="$AITLIB_AGY_RULE_BYTES"

        _ag_rcontent=""
        _ag_cat_rc=0
        _ag_rcontent=$(cat "$_ag_conv_tmp" 2> "$_ag_conv_err") || _ag_cat_rc=$?
        if [ "$_ag_cat_rc" -ne 0 ] || [ -z "$_ag_rcontent" ]; then
            write_error "antigravity rules" "failed: $_ag_rbase" "empty or unreadable after conversion (nothing written)"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_dest_name"
            continue
        fi

        deploy_managed_file "$_ag_rcontent" "$AGY_RULES_DIR/$_ag_dest_name" "antigravity rules" "$_ag_dest_name" ""
        _ag_rres="$MANAGED_FILE_RESULT"
        case "$_ag_rres" in
            created|updated|verified|skipped|failed) ;;
            "accept & adopt")
                write_error "antigravity rules" "failed: $_ag_dest_name" "unexpected accept & adopt (no adopt target)"
                _ag_rres="failed" ;;
            *)
                write_error "antigravity rules" "failed: $_ag_dest_name" "unexpected deploy result: $_ag_rres"
                _ag_rres="failed" ;;
        esac

        if [ "$DRY_RUN" = "true" ]; then
            AGY_TOTAL_BYTES=$((AGY_TOTAL_BYTES + _ag_pre_bytes))
        else
            case "$_ag_rres" in
                created|updated|verified)
                    _ag_post_rc=0
                    antigravity_rule_check_bytes "$AGY_RULES_DIR/$_ag_dest_name" > /dev/null || _ag_post_rc=$?
                    if [ "$_ag_post_rc" -ne 0 ]; then
                        write_error "antigravity rules" "validation failed: $_ag_dest_name" "$AITLIB_AGY_RULE_REASON"
                        _ag_rres="failed"
                    else
                        _ag_post_bytes="$AITLIB_AGY_RULE_BYTES"
                        _ag_rfm_rc=0
                        _ag_rfm_err=$(_agy_rule_has_always_on "$AGY_RULES_DIR/$_ag_dest_name" 2>&1) || _ag_rfm_rc=$?
                        if [ "$_ag_rfm_rc" -eq 0 ]; then
                            AGY_TOTAL_BYTES=$((AGY_TOTAL_BYTES + _ag_post_bytes))
                        elif [ "$_ag_rfm_rc" -eq 1 ]; then
                            write_error "antigravity rules" "validation failed: $_ag_dest_name" "missing leading YAML frontmatter trigger: always_on"
                            _ag_rres="failed"
                        else
                            write_error "antigravity rules" "validation failed: $_ag_dest_name" "$(error_reason "$_ag_rfm_err" "$_ag_rfm_rc")"
                            _ag_rres="failed"
                        fi
                    fi ;;
                skipped)
                    if [ -f "$AGY_RULES_DIR/$_ag_dest_name" ]; then
                        _ag_skip_rc=0
                        antigravity_rule_check_bytes "$AGY_RULES_DIR/$_ag_dest_name" > /dev/null || _ag_skip_rc=$?
                        if [ "${AITLIB_AGY_RULE_BYTES:-0}" -gt 0 ]; then
                            AGY_TOTAL_BYTES=$((AGY_TOTAL_BYTES + AITLIB_AGY_RULE_BYTES))
                        fi
                    fi ;;
            esac
        fi

        deploy_tracker_record "$_ag_rres" "antigravity rules" "$_ag_dest_name"
    done 3<<< "$AGY_RULE_SOURCES"

    # Prune retired rules (backups go OUTSIDE ~/.gemini/config/rules/ into ~/.aitools/backups/antigravity-rules/)
    AGY_RM_KEPT=""
    while IFS= read -r _ag_rm_line; do
        [ -n "$_ag_rm_line" ] || continue
        _ag_rm_name="${_ag_rm_line%%"$AGY_TAB"*}"
        _ag_rm_lc=$(lower_name "$_ag_rm_name")
        if in_list "$_ag_rm_lc" "$AGY_RULE_DESTS_LC"; then continue; fi
        [ -d "$AGY_RULES_DIR" ] || continue
        _ag_rm_path=""
        for _ag_rm_existing in "$AGY_RULES_DIR"/*; do
            [ -f "$_ag_rm_existing" ] || continue
            if [ "$(lower_name "$(basename "$_ag_rm_existing")")" = "$_ag_rm_lc" ]; then
                _ag_rm_path="$_ag_rm_existing"
                break
            fi
        done
        [ -n "$_ag_rm_path" ] || continue
        _ag_rm_dest=$(basename "$_ag_rm_path")

        _ag_rm_rc=0
        _ag_rm_err=$(antigravity_rule_is_fanout "$_ag_rm_path" 2>&1) || _ag_rm_rc=$?
        if [ "$_ag_rm_rc" -eq 0 ]; then
            _ag_rm_why="aitools-fanout marker"
        elif [ "$_ag_rm_rc" -ne 1 ]; then
            write_error "antigravity rules" "retired rule $_ag_rm_dest not removed" "$(error_reason "$_ag_rm_err" "$_ag_rm_rc")"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_rm_dest"
            continue
        else
            write_warn "antigravity rules" "kept $_ag_rm_dest: the rules manifest retires $_ag_rm_name, but the fan-out did not create it -- delete it if it is an old fan-out copy"
            AGY_RM_KEPT="${AGY_RM_KEPT:+$AGY_RM_KEPT, }$_ag_rm_dest"
            continue
        fi

        if [ "$DRY_RUN" = "true" ]; then
            log "[DRY RUN] Would back up and remove $_ag_rm_dest (retired rule; $_ag_rm_why)"
            continue
        fi

        _ag_mk_rc=0
        _ag_mk_out=$(mkdir -p "$AGY_RULES_BAK_DIR" 2>&1) || _ag_mk_rc=$?
        if [ "$_ag_mk_rc" -ne 0 ] || [ ! -d "$AGY_RULES_BAK_DIR" ]; then
            write_error "antigravity rules" "retired rule $_ag_rm_dest not removed" "backup dir failed: $(error_reason "$_ag_mk_out" "${_ag_mk_rc:-1}")"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_rm_dest"
            continue
        fi

        _ag_rm_ts=$(date -u +%Y-%m-%dT%H%M%SZ)
        _ag_rm_bak="$AGY_RULES_BAK_DIR/$_ag_rm_dest.bak.$_ag_rm_ts"
        _ag_rm_bn=1
        while [ -e "$_ag_rm_bak" ] || [ -L "$_ag_rm_bak" ]; do
            _ag_rm_bn=$((_ag_rm_bn + 1))
            _ag_rm_bak="$AGY_RULES_BAK_DIR/$_ag_rm_dest.bak.${_ag_rm_ts}-${_ag_rm_bn}"
        done
        _ag_cp_rc=0
        _ag_cp_out=$(cp "$_ag_rm_path" "$_ag_rm_bak" 2>&1) || _ag_cp_rc=$?
        if [ "$_ag_cp_rc" -ne 0 ] || [ ! -f "$_ag_rm_bak" ] || ! fanout_text_equal "$_ag_rm_path" "$_ag_rm_bak"; then
            write_error "antigravity rules" "retired rule $_ag_rm_dest not removed" "backup failed: $(error_reason "${_ag_cp_out:-backup missing or different}" "${_ag_cp_rc:-1}")"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_rm_dest"
            continue
        fi
        log "Backed up $(display_path "$_ag_rm_path") to $(display_path "$_ag_rm_bak")"

        _ag_del_rc=0
        _ag_del_out=$(rm -f "$_ag_rm_path" 2>&1) || _ag_del_rc=$?
        if [ "$_ag_del_rc" -ne 0 ] || [ -e "$_ag_rm_path" ] || [ -L "$_ag_rm_path" ]; then
            write_error "antigravity rules" "cannot remove retired rule $_ag_rm_dest" "$(error_reason "${_ag_del_out:-still present after rm}" "${_ag_del_rc:-1}")"
            deploy_tracker_record "failed" "antigravity rules" "$_ag_rm_dest"
            continue
        fi
        log "Removed $_ag_rm_dest (retired rule; $_ag_rm_why; backup kept outside rules/)"
        deploy_tracker_record "removed" "antigravity rules" "$_ag_rm_dest"
    done <<< "$AGY_RETIRED_NAMES"

    if [ -n "$AGY_RM_KEPT" ]; then
        write_summary ACTION "" "Antigravity still loads retired rules in ~/.gemini/config/rules: $AGY_RM_KEPT -- delete them unless you wrote them"
    fi

    if [ "$DRY_RUN" = "true" ]; then
        write_summary OK "antigravity rules" "dry run (no files written)"
    else
        # Preserve and log unmanaged rules in ~/.gemini/config/rules/
        _ag_pres_list=""
        for _ag_ex in "$AGY_RULES_DIR"/*; do
            [ -f "$_ag_ex" ] || continue
            _ag_pres_list="${_ag_pres_list}${_ag_ex}
"
        done
        if [ -n "$_ag_pres_list" ]; then
            if _ag_psort=$(printf '%s' "$_ag_pres_list" | LC_ALL=C sort); then
                _ag_pres_list="$_ag_psort"
            fi
            while IFS= read -r _ag_ex; do
                [ -n "$_ag_ex" ] || continue
                _ag_ex_base=$(basename "$_ag_ex")
                case "$_ag_ex_base" in *.bak.*) continue ;; esac
                if ! in_list "$(lower_name "$_ag_ex_base")" "$AGY_RULE_DESTS_LC"; then
                    log "Preserved unmanaged rule: $_ag_ex_base"
                    deploy_tracker_record "preserved" "antigravity rules" "$_ag_ex_base"
                fi
            done <<< "$_ag_pres_list"
        fi

        deploy_tracker_summary "antigravity rules"
        if [ "$_DT_FAILED" -eq 0 ] && [ "$ERRORS" -eq "$_ag_r_errs_before" ]; then
            log_ok "Antigravity rules: $DEPLOY_TRACKER_TEXT in $(display_path "$AGY_RULES_DIR")"
        else
            log "Antigravity rules: $DEPLOY_TRACKER_TEXT in $(display_path "$AGY_RULES_DIR")"
        fi
    fi
fi

# Aggregate budget check across AGENTS.md + all deployed rules/*.md
_ag_budget_msg=""
if ! _ag_budget_msg=$(antigravity_rules_check_budget "$AGY_TOTAL_BYTES"); then
    write_warn "antigravity rules" "$_ag_budget_msg"
fi

# =========================================================================
# Step 4: Informational check for lagging enabled chrome-devtools-plugin
# =========================================================================
_ag_vendored="$SCRIPT_DIR/vendored-skills.json"
if [ -f "$_ag_vendored" ]; then
    antigravity_check_plugin_version_lag "$GEMINI_CONFIG_DIR" "$_ag_vendored"
fi

# =========================================================================
# Step 5: Reconcile ~/.gemini/config/skills.json "exclude" collision guard
# =========================================================================
SKILLS_JSON="$GEMINI_CONFIG_DIR/skills.json"
log "Step 5: Antigravity skills.json exclude guard ($(display_path "$SKILLS_JSON"))"

if ! antigravity_enabled_plugin_info "$GEMINI_CONFIG_DIR" "aitools"; then
    write_error "antigravity skills" "plugin collision check failed" "could not inspect enabled Antigravity plugins in $(display_path "$GEMINI_CONFIG_DIR") (requires node or python3 on PATH)"
else
    _ag_wanted_file="$AGY_WORK/wanted-skills.tsv"
    printf '%s' "$AITLIB_AGY_PLUGIN_SKILLS" > "$_ag_wanted_file"
    _ag_merged_file="$AGY_WORK/skills.json.new"
    _ag_plan_err="$AGY_WORK/skills-plan.err"
    _ag_runtime=""
    if command -v node >/dev/null 2>&1; then
        _ag_runtime="node"
    elif command -v python3 >/dev/null 2>&1; then
        _ag_runtime="python3"
    fi

    if [ -z "$_ag_runtime" ]; then
        write_error "antigravity skills" "skills.json merge failed" "neither node nor python3 found on PATH"
    else
        _ag_plan_out=""
        _ag_plan_rc=0
        if [ "$_ag_runtime" = "node" ]; then
            _ag_plan_out=$(node -e '
const fs = require("fs");
const path = require("path");

const skillsJsonPath = process.argv[1];
const wantedFile = process.argv[2];
const harnessSkillsDir = process.argv[3];
const pluginsRoot = process.argv[4];
const outFile = process.argv[5];
const force = process.argv[6] === "true";

// 1. Compute non-retired harnessSkills (lowercased -> actual name) and
//    managedPool (lowercased): non-retired skills in ~/.aitools/skills +
//    all installed (enabled + disabled) non-aitools plugin skills under ~/.gemini/config/plugins
const harnessSkills = new Map();
const managedPool = new Set();
const retiredSet = new Set();
const manifestPath = path.join(harnessSkillsDir, ".aitools-skills-manifest");
if (fs.existsSync(manifestPath)) {
    try {
        const mLines = fs.readFileSync(manifestPath, "utf8").replace(/^\uFEFF/, "").split(/\r?\n/);
        for (let i = 1; i < mLines.length; i++) {
            const parts = mLines[i].split("\t");
            if (parts.length >= 2 && parts[1].trim() === "retired") {
                retiredSet.add(parts[0].trim().toLowerCase());
            }
        }
    } catch (e) {
        console.error("WARN: could not read skills manifest: " + e.message);
    }
}
try {
    for (const ent of fs.readdirSync(harnessSkillsDir).sort()) {
        if (!ent || ent.startsWith(".") || /\.bak\./i.test(ent)) continue;
        const lc = ent.toLowerCase();
        if (retiredSet.has(lc)) continue;
        const p = path.join(harnessSkillsDir, ent);
        try {
            if (fs.statSync(p).isDirectory()) {
                if (!harnessSkills.has(lc)) harnessSkills.set(lc, ent);
                managedPool.add(lc);
            }
        } catch (e) { /* skip unreadable */ }
    }
} catch (e) {
    if (e.code !== "ENOENT") console.error("WARN: could not list harness skills: " + e.message);
}
try {
    for (const pName of fs.readdirSync(pluginsRoot)) {
        if (!pName || pName.startsWith(".") || pName.toLowerCase() === "aitools") continue;
        const skDir = path.join(pluginsRoot, pName, "skills");
        let skEnts = [];
        try { skEnts = fs.readdirSync(skDir); } catch (e) { continue; }
        for (const sk of skEnts) {
            if (!sk || sk.startsWith(".")) continue;
            try {
                if (fs.statSync(path.join(skDir, sk)).isDirectory()) managedPool.add(sk.toLowerCase());
            } catch (e) { /* skip unreadable */ }
        }
    }
} catch (e) {
    if (e.code !== "ENOENT") console.error("WARN: could not list plugins: " + e.message);
}

// 2. Parse wanted enabled-plugin skills ("<skill>\t<plugin>") and intersect with non-retired harnessSkills
const wantedOwners = {};
const wantedLines = fs.readFileSync(wantedFile, "utf8").split(/\r?\n/);
for (const l of wantedLines) {
    if (!l) continue;
    const idx = l.indexOf("\t");
    const sk = (idx >= 0 ? l.slice(0, idx) : l).trim();
    const owner = idx >= 0 ? l.slice(idx + 1).trim() : "";
    const lc = sk.toLowerCase();
    if (!sk || !harnessSkills.has(lc)) continue;
    const hName = harnessSkills.get(lc);
    if (!(hName in wantedOwners)) wantedOwners[hName] = owner;
}
const wantedSkillNames = Object.keys(wantedOwners).sort();
const wantedExcludes = wantedSkillNames.map(s => "/.agents/skills/" + s);
const wantedExcludesSet = new Set(wantedExcludes);
for (const sk of wantedSkillNames) managedPool.add(sk.toLowerCase());

// 3. Read existing skills.json
let exists = false;
let corrupt = false;
let corruptReason = "";
let doc = {};
try {
    const raw = fs.readFileSync(skillsJsonPath, "utf8");
    exists = true;
    const parsed = JSON.parse(raw.replace(/^\uFEFF/, ""));
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        corrupt = true;
        corruptReason = "root is not a JSON object";
    } else if ("exclude" in parsed && (!Array.isArray(parsed.exclude) || parsed.exclude.some(x => typeof x !== "string"))) {
        corrupt = true;
        corruptReason = "exclude is not an array of strings";
    } else {
        doc = parsed;
    }
} catch (e) {
    if (e.code === "ENOENT") {
        exists = false;
    } else {
        exists = true;
        corrupt = true;
        corruptReason = e.message;
    }
}

if (corrupt && !force) {
    console.log("STATUS\tcorrupt\t" + corruptReason);
    process.exit(0);
}
if (corrupt && force) {
    doc = {};
}

// 4. Reconcile exclude
if (!exists && wantedExcludes.length === 0) {
    console.log("STATUS\tabsent-clean\t0");
    process.exit(0);
}
const hadExcludeKey = Object.prototype.hasOwnProperty.call(doc, "exclude");
const oldExclude = hadExcludeKey ? doc.exclude : [];
if (exists && !corrupt && !hadExcludeKey && wantedExcludes.length === 0) {
    console.log("STATUS\tunchanged\t0");
    process.exit(0);
}

const preserved = [];
const seenPreserved = new Set();
const prefix = "/.agents/skills/";
for (const item of oldExclude) {
    if (item.startsWith(prefix)) {
        const suffix = item.slice(prefix.length);
        if (suffix && !suffix.includes("/") && managedPool.has(suffix.toLowerCase())) {
            continue;
        }
    }
    if (!wantedExcludesSet.has(item) && !seenPreserved.has(item)) {
        seenPreserved.add(item);
        preserved.push(item);
    }
}
const newExclude = preserved.concat(wantedExcludes);

const same = exists && !corrupt && hadExcludeKey &&
    oldExclude.length === newExclude.length &&
    oldExclude.every((v, i) => v === newExclude[i]);

for (const sk of wantedSkillNames) {
    console.log("EXCL\t" + sk + "\t" + wantedOwners[sk]);
}

if (same) {
    console.log("STATUS\tunchanged\t" + wantedExcludes.length);
    process.exit(0);
}

const oldSet = new Set(oldExclude);
const newSet = new Set(newExclude);
for (const x of newExclude) { if (!oldSet.has(x)) console.log("DIFF\tadded exclude: " + x); }
for (const x of oldExclude) { if (!newSet.has(x)) console.log("DIFF\tremoved exclude: " + x); }

doc.exclude = newExclude;
fs.writeFileSync(outFile, JSON.stringify(doc, null, 2) + "\n", "utf8");
const kind = corrupt ? "forced-corrupt" : (exists ? "update" : "create");
console.log("STATUS\t" + kind + "\t" + wantedExcludes.length);
' "$SKILLS_JSON" "$_ag_wanted_file" "$HOME/.aitools/skills" "$GEMINI_CONFIG_DIR/plugins" "$_ag_merged_file" "$FORCE" 2>"$_ag_plan_err") || _ag_plan_rc=$?
        else
            _ag_plan_out=$(python3 -c '
import errno, json, os, re, sys

skills_json_path, wanted_file, harness_skills_dir, plugins_root, out_file, force_arg = sys.argv[1:7]
force = force_arg == "true"

harness_skills = {}
managed_pool = set()
retired_set = set()
manifest_path = os.path.join(harness_skills_dir, ".aitools-skills-manifest")
if os.path.isfile(manifest_path):
    try:
        with open(manifest_path, "r", encoding="utf-8-sig") as mf:
            lines = mf.read().splitlines()
        for line in lines[1:]:
            parts = line.split("\t")
            if len(parts) >= 2 and parts[1].strip() == "retired":
                retired_set.add(parts[0].strip().lower())
    except OSError as e:
        sys.stderr.write("WARN: could not read skills manifest: " + str(e) + "\n")

try:
    for ent in sorted(os.listdir(harness_skills_dir)):
        if not ent or ent.startswith(".") or re.search(r"\.bak\.", ent, re.I):
            continue
        lc = ent.lower()
        if lc in retired_set:
            continue
        if os.path.isdir(os.path.join(harness_skills_dir, ent)):
            if lc not in harness_skills:
                harness_skills[lc] = ent
            managed_pool.add(lc)
except OSError as e:
    if e.errno != errno.ENOENT:
        sys.stderr.write("WARN: could not list harness skills: " + str(e) + "\n")

try:
    for p_name in os.listdir(plugins_root):
        if not p_name or p_name.startswith(".") or p_name.lower() == "aitools":
            continue
        sk_dir = os.path.join(plugins_root, p_name, "skills")
        try:
            sk_ents = os.listdir(sk_dir)
        except OSError:
            continue
        for sk in sk_ents:
            if not sk or sk.startswith("."):
                continue
            if os.path.isdir(os.path.join(sk_dir, sk)):
                managed_pool.add(sk.lower())
except OSError as e:
    if e.errno != errno.ENOENT:
        sys.stderr.write("WARN: could not list plugins: " + str(e) + "\n")

wanted_owners = {}
with open(wanted_file, "r", encoding="utf-8") as f:
    for line in f:
        line = line.rstrip("\r\n")
        if not line:
            continue
        if "\t" in line:
            sk, owner = line.split("\t", 1)
        else:
            sk, owner = line, ""
        sk = sk.strip()
        owner = owner.strip()
        lc = sk.lower()
        if not sk or lc not in harness_skills:
            continue
        h_name = harness_skills[lc]
        if h_name not in wanted_owners:
            wanted_owners[h_name] = owner

wanted_skill_names = sorted(wanted_owners.keys())
wanted_excludes = ["/.agents/skills/" + s for s in wanted_skill_names]
wanted_excludes_set = set(wanted_excludes)
for sk in wanted_skill_names:
    managed_pool.add(sk.lower())

exists = False
corrupt = False
corrupt_reason = ""
doc = {}
try:
    with open(skills_json_path, "r", encoding="utf-8-sig") as f:
        raw = f.read()
    exists = True
    parsed = json.loads(raw)
    if not isinstance(parsed, dict):
        corrupt = True
        corrupt_reason = "root is not a JSON object"
    elif "exclude" in parsed and (not isinstance(parsed["exclude"], list) or any(not isinstance(x, str) for x in parsed["exclude"])):
        corrupt = True
        corrupt_reason = "exclude is not an array of strings"
    else:
        doc = parsed
except OSError as e:
    if e.errno == errno.ENOENT:
        exists = False
    else:
        exists = True
        corrupt = True
        corrupt_reason = str(e)
except Exception as e:
    exists = True
    corrupt = True
    corrupt_reason = str(e)

if corrupt and not force:
    print("STATUS\tcorrupt\t" + corrupt_reason)
    sys.exit(0)
if corrupt and force:
    doc = {}

if not exists and len(wanted_excludes) == 0:
    print("STATUS\tabsent-clean\t0")
    sys.exit(0)

had_exclude_key = "exclude" in doc
old_exclude = doc["exclude"] if had_exclude_key else []
if exists and not corrupt and not had_exclude_key and len(wanted_excludes) == 0:
    print("STATUS\tunchanged\t0")
    sys.exit(0)

preserved = []
seen_preserved = set()
prefix = "/.agents/skills/"
for item in old_exclude:
    if item.startswith(prefix):
        suffix = item[len(prefix):]
        if suffix and "/" not in suffix and suffix.lower() in managed_pool:
            continue
    if item not in wanted_excludes_set and item not in seen_preserved:
        seen_preserved.add(item)
        preserved.append(item)

new_exclude = preserved + wanted_excludes
same = exists and not corrupt and had_exclude_key and old_exclude == new_exclude

for sk in wanted_skill_names:
    print("EXCL\t" + sk + "\t" + wanted_owners[sk])

if same:
    print("STATUS\tunchanged\t" + str(len(wanted_excludes)))
    sys.exit(0)

old_set = set(old_exclude)
new_set = set(new_exclude)
for x in new_exclude:
    if x not in old_set:
        print("DIFF\tadded exclude: " + x)
for x in old_exclude:
    if x not in new_set:
        print("DIFF\tremoved exclude: " + x)

doc["exclude"] = new_exclude
with open(out_file, "w", encoding="utf-8", newline="\n") as outf:
    json.dump(doc, outf, indent=2, ensure_ascii=False)
    outf.write("\n")

kind = "forced-corrupt" if corrupt else ("update" if exists else "create")
print("STATUS\t" + kind + "\t" + str(len(wanted_excludes)))
' "$SKILLS_JSON" "$_ag_wanted_file" "$HOME/.aitools/skills" "$GEMINI_CONFIG_DIR/plugins" "$_ag_merged_file" "$FORCE" 2>"$_ag_plan_err") || _ag_plan_rc=$?
        fi

        if [ -s "$_ag_plan_err" ]; then
            while IFS= read -r _ag_el; do
                case "$_ag_el" in
                    "WARN: "*) log_warn "${_ag_el#WARN: }" ;;
                    "") ;;
                    *) log_detail "skills.json plan: $_ag_el" ;;
                esac
            done < "$_ag_plan_err"
        fi

        if [ "$_ag_plan_rc" -ne 0 ]; then
            write_error "antigravity skills" "skills.json merge failed" "$(error_reason "$(cat "$_ag_plan_err")" "$_ag_plan_rc")"
        else
            _ag_sk_status=""
            _ag_sk_arg=""
            _ag_sk_details=""
            while IFS= read -r _ag_pl; do
                [ -n "$_ag_pl" ] || continue
                case "$_ag_pl" in
                    "STATUS$AGY_TAB"*)
                        _ag_sr="${_ag_pl#STATUS"$AGY_TAB"}"
                        _ag_sk_status="${_ag_sr%%"$AGY_TAB"*}"
                        _ag_sk_arg="${_ag_sr#*"$AGY_TAB"}" ;;
                    "DIFF$AGY_TAB"*)
                        log_detail "skills.json: ${_ag_pl#DIFF"$AGY_TAB"}" ;;
                    "EXCL$AGY_TAB"*)
                        _ag_er="${_ag_pl#EXCL"$AGY_TAB"}"
                        _ag_esk="${_ag_er%%"$AGY_TAB"*}"
                        _ag_eow="${_ag_er#*"$AGY_TAB"}"
                        _ag_sk_details="${_ag_sk_details}/.agents/skills/${_ag_esk}: excluded (plugin ${_ag_eow})
" ;;
                esac
            done <<< "$_ag_plan_out"

            case "$_ag_sk_status" in
                corrupt)
                    write_error "antigravity skills" "invalid skills.json" "$(display_path "$SKILLS_JSON") is invalid JSON ($_ag_sk_arg) -- fix it or re-run with --force" ;;
                absent-clean)
                    if [ "$DRY_RUN" = "true" ]; then
                        log "[DRY RUN] No colliding enabled plugin skills and skills.json absent -- nothing to write"
                        write_summary OK "antigravity skills" "dry run (no files written)"
                    else
                        log "No colliding enabled plugin skills and skills.json absent -- nothing to write"
                        write_summary OK "antigravity skills" "verified (no collisions)"
                    fi ;;
                unchanged)
                    if [ "$DRY_RUN" = "true" ]; then
                        log "[DRY RUN] $(display_path "$SKILLS_JSON") already up to date"
                        write_summary OK "antigravity skills" "dry run (no files written)"
                    else
                        while IFS= read -r _ag_dl; do
                            [ -n "$_ag_dl" ] || continue
                            write_summary DETAIL "antigravity skills" "$_ag_dl"
                        done <<< "$_ag_sk_details"
                        if [ "${_ag_sk_arg:-0}" -gt 0 ]; then
                            log_ok "Antigravity skills.json verified ($_ag_sk_arg excluded)"
                            write_summary OK "antigravity skills" "verified ($_ag_sk_arg excluded)"
                        else
                            log_ok "Antigravity skills.json verified (no collisions)"
                            write_summary OK "antigravity skills" "verified (no collisions)"
                        fi
                    fi ;;
                create|update|forced-corrupt)
                    if [ "$DRY_RUN" = "true" ]; then
                        log "[DRY RUN] Would write $(display_path "$SKILLS_JSON") ($_ag_sk_arg managed exclude(s))"
                        write_summary OK "antigravity skills" "dry run (no files written)"
                    else
                        _ag_had_existing=false
                        _ag_rollback_copy=""
                        if [ -f "$SKILLS_JSON" ]; then
                            _ag_had_existing=true
                            _ag_orig_rc=0
                            _ag_orig_out=$(cp "$SKILLS_JSON" "$AGY_WORK/skills.json.orig" 2>&1) || _ag_orig_rc=$?
                            if [ "$_ag_orig_rc" -eq 0 ] && [ -f "$AGY_WORK/skills.json.orig" ]; then
                                _ag_rollback_copy="$AGY_WORK/skills.json.orig"
                            else
                                log_warn "Could not stage rollback copy of $(display_path "$SKILLS_JSON"): $(error_reason "$_ag_orig_out" "${_ag_orig_rc:-1}")"
                            fi
                            if [ "$_ag_sk_status" = "forced-corrupt" ]; then
                                write_warn "antigravity skills" "overwriting invalid $(display_path "$SKILLS_JSON") (--force; backup kept)"
                            fi
                            backup_file "$SKILLS_JSON"
                        fi

                        _ag_tmp_target="${SKILLS_JSON}.tmp.$$"
                        _ag_wr_rc=0
                        _ag_wr_out=$(cp "$_ag_merged_file" "$_ag_tmp_target" 2>&1) || _ag_wr_rc=$?
                        if [ "$_ag_wr_rc" -eq 0 ]; then
                            _ag_wr_out=$(mv -f "$_ag_tmp_target" "$SKILLS_JSON" 2>&1) || _ag_wr_rc=$?
                        fi
                        if [ "$_ag_wr_rc" -ne 0 ]; then
                            if [ -e "$_ag_tmp_target" ] || [ -L "$_ag_tmp_target" ]; then
                                _ag_rmt_out=$(rm -f "$_ag_tmp_target" 2>&1) || log_warn "Could not remove temp file $_ag_tmp_target: $_ag_rmt_out"
                            fi
                            write_error "antigravity skills" "cannot write skills.json" "$(error_reason "$_ag_wr_out" "$_ag_wr_rc")"
                        else
                            # Post-write JSON validation (non-empty object + exclude array of strings)
                            _ag_val_rc=0
                            _ag_val_out=""
                            if [ "$_ag_runtime" = "node" ]; then
                                _ag_val_out=$(node -e '
const fs = require("fs");
const raw = fs.readFileSync(process.argv[1], "utf8");
if (!raw.trim()) { console.error("file is empty"); process.exit(1); }
const d = JSON.parse(raw.replace(/^\uFEFF/, ""));
if (!d || typeof d !== "object" || Array.isArray(d)) { console.error("not a JSON object"); process.exit(1); }
if (!Array.isArray(d.exclude) || d.exclude.some(x => typeof x !== "string")) { console.error("exclude must be an array of strings"); process.exit(1); }
' "$SKILLS_JSON" 2>&1) || _ag_val_rc=$?
                            else
                                _ag_val_out=$(python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8-sig") as f:
    raw = f.read()
if not raw.strip():
    sys.stderr.write("file is empty\n")
    sys.exit(1)
d = json.loads(raw)
if not isinstance(d, dict):
    sys.stderr.write("not a JSON object\n")
    sys.exit(1)
ex = d.get("exclude")
if not isinstance(ex, list) or any(not isinstance(x, str) for x in ex):
    sys.stderr.write("exclude must be an array of strings\n")
    sys.exit(1)
' "$SKILLS_JSON" 2>&1) || _ag_val_rc=$?
                            fi

                            if [ "$_ag_val_rc" -ne 0 ]; then
                                if [ "$_ag_had_existing" = "true" ] && [ -n "$_ag_rollback_copy" ]; then
                                    _ag_rb_out=$(cp "$_ag_rollback_copy" "$SKILLS_JSON" 2>&1) || log_warn "Rollback of $(display_path "$SKILLS_JSON") failed: $_ag_rb_out"
                                elif [ "$_ag_had_existing" != "true" ]; then
                                    _ag_rb_out=$(rm -f "$SKILLS_JSON" 2>&1) || log_warn "Cleanup of invalid $(display_path "$SKILLS_JSON") failed: $_ag_rb_out"
                                fi
                                write_error "antigravity skills" "validation failed: skills.json" "$(error_reason "$_ag_val_out" "$_ag_val_rc")"
                            else
                                while IFS= read -r _ag_dl; do
                                    [ -n "$_ag_dl" ] || continue
                                    write_summary DETAIL "antigravity skills" "$_ag_dl"
                                done <<< "$_ag_sk_details"
                                _ag_verb="updated"
                                if [ "$_ag_sk_status" = "create" ]; then _ag_verb="created"; fi
                                log_ok "Antigravity skills.json ${_ag_verb} ($_ag_sk_arg excluded)"
                                write_summary OK "antigravity skills" "${_ag_verb} ($_ag_sk_arg excluded)"
                            fi
                        fi
                    fi ;;
                *)
                    write_error "antigravity skills" "unexpected skills.json merge status" "${_ag_sk_status:-empty}" ;;
            esac
        fi
    fi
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
