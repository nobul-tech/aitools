#!/usr/bin/env bash
# setup-user-codex.sh -- Deploy ~/.codex/AGENTS.md and merge ~/.codex/config.toml (macOS/Linux)
# Safe to re-run -- checks each file and skips what is already up to date.
# Platform: macOS/Linux. On Windows, use setup-user-codex.ps1.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Intent:
#   Purpose: Deploy inlined user instructions and Always-On harness rules into
#     ~/.codex/AGENTS.md (enforcing Codex's 65,536-byte project_doc_max_bytes
#     cap) and merge managed keys into ~/.codex/config.toml via toml_config_merge
#     when OpenAI Codex CLI or its config directory is installed.
#   Scope: POSIX user-scope Codex fan-out (~/.codex/AGENTS.md and
#     ~/.codex/config.toml). Relies exclusively on universal ~/.agents/skills/
#     for skills and never creates ~/.codex/skills/ or ~/.codex/rules/. Windows
#     lives in scripts/setup-user-codex.ps1.
#   Audience: `aitools` / `aitools install` orchestrators, MDM endpoints, Codex
#     CLI users on macOS/Linux, and automated test suites.
#
# Does two things (only when $CODEX_HOME / ~/.codex exists or codex CLI is installed):
#   1. Deploys inlined ~/.codex/AGENTS.md from ~/.aitools/instructions/USER.md
#      and non-retired ~/.aitools/rules/*.md (honoring .aitools-rules-manifest),
#      enforcing <= 65,536 UTF-8 bytes pre-write and post-write (with rollback on
#      violation) and emitting a non-blocking WARN if AGENTS.override.md exists.
#   2. Merges managed defaults (project_doc_max_bytes = 65536,
#      [features] multi_agent = true) + optional profile.json codex.config leaves
#      into ~/.codex/config.toml via toml_config_merge (preserving [hooks.state],
#      user tables/keys, and comments).
#
# Managed:
#   ~/.codex/AGENTS.md (compiled from ~/.aitools/instructions/USER.md + ~/.aitools/rules/*.md; no adopt)
#   ~/.codex/config.toml managed keys: project_doc_max_bytes, features.multi_agent,
#     plus every leaf of profile.json codex.config (profile overrides defaults)
# Preserved / untouched:
#   ~/.codex/config.toml: [hooks.state], all other user keys, tables, comments, blank lines
#   ~/.codex/AGENTS.override.md (never modified; non-blocking WARN when present)
#   ~/.codex/skills/ (including ~/.codex/skills/.system/): NEVER created or modified
#     (Codex reads universal ~/.agents/skills/ fanned out by setup-user-agents.sh)
#   ~/.codex/rules/: NEVER created or written with Markdown (Starlark execpolicy only)
#
# Usage: setup-user-codex.sh [--dry-run] [--force] [--help]

# --- BEGIN codex body (extracted by build-deploy) ---
set -euo pipefail

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-user-codex"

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
            write_error "codex" "bad arguments" "unknown option: $arg (see --help)"
            exit 1 ;;
    esac
done
[ "${AITOOLS_DRY_RUN:-}" = "1" ] && DRY_RUN=true
[ "${AITOOLS_FORCE:-}" = "1" ] && FORCE=true
if [ "$FORCE" = "true" ]; then export AITOOLS_FORCE=1; fi
[ "$DRY_RUN" = "true" ] && log "[DRY RUN] Preview mode -- no files will be written"

# --- Presence guard: never create ~/.codex when neither dir nor codex CLI exists ---
CODEX_DIR="$(codex_config_dir)"
if ! codex_is_installed; then
    log "Codex CLI and config directory ($(display_path "$CODEX_DIR")) not found -- skipping (not installed)"
    write_summary OK "codex" "n/a (not installed)"
    exit 0
fi

# Ensure $CODEX_DIR exists when codex CLI is installed (respecting --dry-run)
if { [ -e "$CODEX_DIR" ] || [ -L "$CODEX_DIR" ]; } && [ ! -d "$CODEX_DIR" ]; then
    write_error "codex" "cannot create config dir" "$(display_path "$CODEX_DIR") is not a directory"
    exit 1
fi
if [ ! -d "$CODEX_DIR" ]; then
    if [ "$DRY_RUN" = "true" ]; then
        log "[DRY RUN] Would create $(display_path "$CODEX_DIR")"
    else
        _cx_mk_rc=0
        _cx_mk_out=$(mkdir -p "$CODEX_DIR" 2>&1) || _cx_mk_rc=$?
        if [ "$_cx_mk_rc" -ne 0 ] || [ ! -d "$CODEX_DIR" ]; then
            write_error "codex" "cannot create config dir" "$(error_reason "${_cx_mk_out:-mkdir failed}" "${_cx_mk_rc:-1}")"
            exit 1
        fi
    fi
fi

CODEX_WORK=""
_cx_wk_rc=0
CODEX_WORK=$(mktemp -d 2>&1) || _cx_wk_rc=$?
if [ "$_cx_wk_rc" -ne 0 ] || [ ! -d "$CODEX_WORK" ]; then
    write_error "codex" "no work directory" "$(error_reason "$CODEX_WORK" "${_cx_wk_rc:-1}")"
    exit 1
fi
# Chain _aitools_embed_cleanup when running as a build-deploy.sh MDM script so
# our EXIT trap never shadows the embedded profile resolver's cleanup handler.
_codex_cleanup_work() {
    if [ -n "${CODEX_WORK:-}" ]; then rm -rf "$CODEX_WORK"; fi
    if declare -F _aitools_embed_cleanup >/dev/null 2>&1; then _aitools_embed_cleanup; fi
}
trap _codex_cleanup_work EXIT

# =========================================================================
# Step 1: Deploy inlined ~/.codex/AGENTS.md (USER.md + Always-On harness rules)
# =========================================================================
USER_MD_SRC="$HOME/.aitools/instructions/USER.md"
HARNESS_RULES_DIR="$HOME/.aitools/rules"
CODEX_RULES_MANIFEST="$HARNESS_RULES_DIR/.aitools-rules-manifest"
AGENTS_DEST="$CODEX_DIR/AGENTS.md"
CODEX_OVERRIDE="$CODEX_DIR/AGENTS.override.md"
CODEX_AGENTS_MAX_BYTES=65536
CODEX_POSTWRITE_MAX_BYTES="$CODEX_AGENTS_MAX_BYTES"
if [ -n "${AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES:-}" ]; then
    case "$AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES" in
        *[!0-9]*) ;;
        *) CODEX_POSTWRITE_MAX_BYTES="$AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES" ;;
    esac
fi

log "Step 1: Codex user instructions ($(display_path "$AGENTS_DEST"))"

# Non-blocking warning if AGENTS.override.md exists (Codex gives it precedence over AGENTS.md)
if [ -e "$CODEX_OVERRIDE" ] || [ -L "$CODEX_OVERRIDE" ]; then
    write_warn "codex agents" "AGENTS.override.md exists at $(display_path "$CODEX_OVERRIDE") and shadows AGENTS.md in Codex"
fi

CX_TAB=$(printf '\t')
CX_RETIRED_LC=""
CX_LISTED_NAMES=""
CX_RULES_NEED_REBUILD=false
CX_MANIFEST_FAILED=false
CX_RULES_DIR_READABLE=false
CX_RULES_DIR_FAILED=false
CX_RULES_REBUILD_HINT="Run aitools to rebuild ~/.aitools/rules and its manifest"

if [ -d "$HARNESS_RULES_DIR" ]; then
    if [ ! -r "$HARNESS_RULES_DIR" ] || [ ! -x "$HARNESS_RULES_DIR" ]; then
        write_error "codex agents" "cannot read harness rules" "$(display_path "$HARNESS_RULES_DIR"): permission denied"
        CX_RULES_DIR_FAILED=true
    else
        CX_RULES_DIR_READABLE=true
    fi
fi

if [ "$CX_RULES_DIR_READABLE" = "true" ]; then
    if [ ! -e "$CODEX_RULES_MANIFEST" ] && [ ! -L "$CODEX_RULES_MANIFEST" ]; then
        log "No rules manifest at $(display_path "$CODEX_RULES_MANIFEST") -- every rule inlined"
    else
        _cx_m_out=""
        _cx_m_rc=0
        _cx_m_out=$(read_rules_manifest "$CODEX_RULES_MANIFEST" 2>&1) || _cx_m_rc=$?
        if [ "$_cx_m_rc" -ne 0 ]; then
            write_error "codex agents" "cannot read rules manifest" "$(error_reason "$_cx_m_out" "$_cx_m_rc")"
            log "every rule inlined"
            CX_MANIFEST_FAILED=true
        elif [ "$_cx_m_out" = "header-bad" ]; then
            log_detail "rules manifest $(display_path "$CODEX_RULES_MANIFEST"): the first line is not \"$RULES_MANIFEST_HEADER\""
            write_action "codex agents" "bad rules manifest header -- run: aitools (every rule inlined)" "$CX_RULES_REBUILD_HINT"
        else
            while IFS= read -r _cx_ml; do
                [ -n "$_cx_ml" ] || continue
                case "$_cx_ml" in
                    "invalid$CX_TAB"*)
                        CX_RULES_NEED_REBUILD=true
                        write_warn "codex agents" "rules manifest line ignored: ${_cx_ml#invalid"$CX_TAB"} -- run: aitools" ;;
                    "rule$CX_TAB"*)
                        _cx_mrest="${_cx_ml#rule"$CX_TAB"}"
                        _cx_mname="${_cx_mrest%%"$CX_TAB"*}"
                        _cx_msrc="${_cx_mrest#*"$CX_TAB"}"
                        if [ "$_cx_msrc" = "retired" ]; then
                            CX_RETIRED_LC="${CX_RETIRED_LC}$(lower_name "$_cx_mname")
"
                        else
                            CX_LISTED_NAMES="${CX_LISTED_NAMES}${_cx_mname}
"
                        fi ;;
                esac
            done <<< "$_cx_m_out"
        fi
    fi
fi

CX_RULE_SOURCES=""
CX_RULE_BROKEN=""
CX_FOUND_LC=""
if [ "$CX_RULES_DIR_READABLE" = "true" ]; then
    for _cx_rsrc in "$HARNESS_RULES_DIR"/*; do
        if [ ! -e "$_cx_rsrc" ] && [ ! -L "$_cx_rsrc" ]; then
            continue
        fi
        _cx_rbase=$(basename "$_cx_rsrc")
        case "$(rule_name_kind "$_cx_rbase")" in
            rule) ;;
            backup|hidden) continue ;;
            *) log "Ignoring non-rule file in harness rules: $_cx_rbase (only *.md is inlined)"
               continue ;;
        esac
        _cx_rlc=$(lower_name "$_cx_rbase")
        if in_list "$_cx_rlc" "$CX_RETIRED_LC"; then
            log "Not inlined: $_cx_rbase (retired in the rules manifest)"
            continue
        fi
        CX_FOUND_LC="${CX_FOUND_LC}${_cx_rlc}
"
        if [ -L "$_cx_rsrc" ] && [ ! -e "$_cx_rsrc" ]; then
            CX_RULE_BROKEN="${CX_RULE_BROKEN}${_cx_rbase}
"
            continue
        fi
        if [ ! -f "$_cx_rsrc" ]; then
            log "Ignoring non-file in harness rules: $_cx_rbase"
            continue
        fi
        CX_RULE_SOURCES="${CX_RULE_SOURCES}${_cx_rsrc}
"
    done

    if [ -n "$CX_RULE_SOURCES" ]; then
        if _cx_sorted=$(printf '%s' "$CX_RULE_SOURCES" | LC_ALL=C sort); then
            CX_RULE_SOURCES="${_cx_sorted}
"
        else
            write_warn "codex agents" "could not sort harness rules (sort failed): inlining in directory order"
        fi
    fi
    if [ -n "$CX_RULE_BROKEN" ]; then
        if _cx_sorted=$(printf '%s' "$CX_RULE_BROKEN" | LC_ALL=C sort); then
            CX_RULE_BROKEN="${_cx_sorted}
"
        else
            write_warn "codex agents" "could not sort dangling harness rules (sort failed): reporting in directory order"
        fi
    fi

    while IFS= read -r _cx_mname; do
        [ -n "$_cx_mname" ] || continue
        if ! in_list "$(lower_name "$_cx_mname")" "$CX_FOUND_LC"; then
            CX_RULES_NEED_REBUILD=true
            write_warn "codex agents" "not inlined: $_cx_mname is in the rules manifest but not in $(display_path "$HARNESS_RULES_DIR") -- run: aitools"
        fi
    done <<< "$CX_LISTED_NAMES"
    if [ "$CX_RULES_NEED_REBUILD" = "true" ]; then
        write_summary ACTION "" "$CX_RULES_REBUILD_HINT"
    fi
fi

CX_HAS_USER_MD=false
if [ -f "$USER_MD_SRC" ]; then
    CX_HAS_USER_MD=true
fi

if [ "$CX_HAS_USER_MD" != "true" ] && [ -z "$CX_RULE_SOURCES" ] && [ -z "$CX_RULE_BROKEN" ]; then
    log "No staged user instructions or harness rules -- skipping AGENTS.md"
    if [ "$CX_MANIFEST_FAILED" != "true" ] && [ "$CX_RULES_DIR_FAILED" != "true" ]; then
        write_summary OK "codex agents" "n/a (no staged instructions)"
    fi
else
    deploy_tracker_init
    _cx_a_errs_before=$ERRORS
    _cx_src_err=false

    if [ "$CX_RULES_DIR_FAILED" = "true" ]; then
        deploy_tracker_record "failed" "codex agents" "rules"
        _cx_src_err=true
    fi
    if [ "$CX_MANIFEST_FAILED" = "true" ]; then
        deploy_tracker_record "failed" "codex agents" ".aitools-rules-manifest"
    fi

    while IFS= read -r _cx_broken; do
        [ -n "$_cx_broken" ] || continue
        write_error "codex agents" "failed: $_cx_broken" "dangling symlink in $(display_path "$HARNESS_RULES_DIR")"
        deploy_tracker_record "failed" "codex agents" "$_cx_broken"
        _cx_src_err=true
    done <<< "$CX_RULE_BROKEN"

    # Build deduplicated rule list file (one absolute path per line)
    _cx_rules_list="$CODEX_WORK/rules.list"
    : > "$_cx_rules_list"
    _cx_seen_lc=""
    while IFS= read -r _cx_rsrc; do
        [ -n "$_cx_rsrc" ] || continue
        _cx_rbase=$(basename "$_cx_rsrc")
        _cx_rlc=$(lower_name "$_cx_rbase")
        if in_list "$_cx_rlc" "$_cx_seen_lc"; then
            write_error "codex agents" "failed: $_cx_rbase" "$_cx_rbase duplicates another harness rule differing only in case"
            deploy_tracker_record "failed" "codex agents" "$_cx_rbase"
            _cx_src_err=true
            continue
        fi
        _cx_seen_lc="${_cx_seen_lc}${_cx_rlc}
"
        if [ ! -r "$_cx_rsrc" ]; then
            write_error "codex agents" "failed: $_cx_rbase" "cannot read $(display_path "$_cx_rsrc"): permission denied"
            deploy_tracker_record "failed" "codex agents" "$_cx_rbase"
            _cx_src_err=true
            continue
        fi
        printf '%s\n' "$_cx_rsrc" >> "$_cx_rules_list"
    done <<< "$CX_RULE_SOURCES"

    if [ "$CX_HAS_USER_MD" = "true" ] && [ ! -r "$USER_MD_SRC" ]; then
        write_error "codex agents" "cannot read USER.md" "$(display_path "$USER_MD_SRC"): permission denied"
        deploy_tracker_record "failed" "codex agents" "AGENTS.md"
        _cx_src_err=true
    fi

    if [ "$_cx_src_err" != "true" ]; then
        _cx_built="$CODEX_WORK/AGENTS.md.new"
        _cx_build_err="$CODEX_WORK/build.err"
        _cx_user_arg=""
        if [ "$CX_HAS_USER_MD" = "true" ]; then
            _cx_user_arg="$USER_MD_SRC"
        fi
        _cx_asm_rc=0
        perl -e '
            use strict; use warnings;
            use File::Basename qw(basename);
            my ($user_path, $rules_list, $out_path) = @ARGV;
            sub read_norm {
                my ($p) = @_;
                open my $fh, "<:raw", $p or die "cannot read $p: $!\n";
                local $/; my $t = <$fh>; close $fh;
                $t = "" unless defined $t;
                $t =~ s/\A\xEF\xBB\xBF//;
                $t =~ s/\r\n?/\n/g;
                if ($t =~ /\A---[ \t]*\n(.*?\n)?---[ \t]*(?:\n|\z)/s) {
                    $t = substr($t, $+[0]);
                    $t =~ s/\A\n+//;
                }
                $t =~ s/\n+\z//;
                return $t;
            }
            my $out = "<!-- aitools-generated: setup-user-codex (managed file -- edit ~/.aitools sources, not this file) -->\n\n";
            my $has_user = 0;
            if (defined $user_path && $user_path ne "") {
                my $u = read_norm($user_path);
                if ($u ne "") {
                    $out .= $u . "\n";
                    $has_user = 1;
                }
            }
            my @rules;
            open my $lf, "<", $rules_list or die "cannot read $rules_list: $!\n";
            while (my $line = <$lf>) {
                chomp $line;
                push @rules, $line if $line ne "";
            }
            close $lf;
            if (@rules) {
                $out .= "\n---\n\n" if $has_user;
                $out .= "# Shared Harness Rules\n";
                for my $rp (@rules) {
                    my $name = basename($rp);
                    my $body = read_norm($rp);
                    $out .= "\n<!-- rule: $name -->\n\n";
                    $out .= $body . "\n" if $body ne "";
                }
            }
            $out =~ s/\n+\z/\n/;
            open my $of, ">:raw", $out_path or die "cannot write $out_path: $!\n";
            print $of $out;
            close $of or die "cannot close $out_path: $!\n";
        ' -- "$_cx_user_arg" "$_cx_rules_list" "$_cx_built" 2> "$_cx_build_err" || _cx_asm_rc=$?

        if [ "$_cx_asm_rc" -ne 0 ] || [ ! -f "$_cx_built" ]; then
            write_error "codex agents" "cannot assemble AGENTS.md" "$(error_reason "$(cat "$_cx_build_err")" "${_cx_asm_rc:-1}")"
            deploy_tracker_record "failed" "codex agents" "AGENTS.md"
        else
            _cx_pre_bytes=$(perl -e 'my $s = -s $ARGV[0]; print defined($s) ? $s : 0' -- "$_cx_built")
            if [ "$_cx_pre_bytes" -le 0 ]; then
                write_error "codex agents" "validation failed: AGENTS.md" "assembled AGENTS.md is empty"
                deploy_tracker_record "failed" "codex agents" "AGENTS.md"
            elif [ "$_cx_pre_bytes" -gt "$CODEX_AGENTS_MAX_BYTES" ]; then
                write_error "codex agents" "validation failed: AGENTS.md" "AGENTS.md is $_cx_pre_bytes bytes (exceeds Codex project_doc_max_bytes cap of $CODEX_AGENTS_MAX_BYTES bytes)"
                deploy_tracker_record "failed" "codex agents" "AGENTS.md"
            else
                _cx_content=""
                _cx_cat_rc=0
                _cx_content=$(cat "$_cx_built" 2> "$_cx_build_err") || _cx_cat_rc=$?
                if [ "$_cx_cat_rc" -ne 0 ] || [ -z "$_cx_content" ]; then
                    write_error "codex agents" "cannot read assembled AGENTS.md" "$(error_reason "$(cat "$_cx_build_err")" "${_cx_cat_rc:-1}")"
                    deploy_tracker_record "failed" "codex agents" "AGENTS.md"
                else
                    _cx_had_existing=false
                    if [ "$DRY_RUN" != "true" ] && [ -f "$AGENTS_DEST" ]; then
                        _cx_had_existing=true
                        _cx_orig_rc=0
                        _cx_orig_out=$(cp "$AGENTS_DEST" "$CODEX_WORK/agents.md.orig" 2>&1) || _cx_orig_rc=$?
                        if [ "$_cx_orig_rc" -ne 0 ]; then
                            log_warn "Could not stage rollback copy of $(display_path "$AGENTS_DEST"): $(error_reason "$_cx_orig_out" "$_cx_orig_rc")"
                        fi
                    fi

                    deploy_managed_file "$_cx_content" "$AGENTS_DEST" "codex agents" "AGENTS.md" ""
                    _cx_res="$MANAGED_FILE_RESULT"
                    case "$_cx_res" in
                        created|updated|verified|skipped|failed) ;;
                        "accept & adopt")
                            write_error "codex agents" "failed: AGENTS.md" "unexpected accept & adopt (no adopt target)"
                            _cx_res="failed" ;;
                        *)
                            write_error "codex agents" "unexpected deploy result for AGENTS.md" "$_cx_res"
                            _cx_res="failed" ;;
                    esac

                    if [ "$DRY_RUN" != "true" ]; then
                        case "$_cx_res" in
                            created|updated|verified)
                                _cx_post_bytes=$(perl -e 'my $s = -s $ARGV[0]; print defined($s) ? $s : -1' -- "$AGENTS_DEST")
                                if [ "$_cx_post_bytes" -le 0 ] || [ "$_cx_post_bytes" -gt "$CODEX_POSTWRITE_MAX_BYTES" ]; then
                                    write_error "codex agents" "validation failed: AGENTS.md" "written AGENTS.md is $_cx_post_bytes bytes (must be 1..$CODEX_POSTWRITE_MAX_BYTES bytes)"
                                    if [ "$_cx_res" = "updated" ] && [ "$_cx_had_existing" = "true" ] && [ -f "$CODEX_WORK/agents.md.orig" ]; then
                                        _cx_rb_out=$(cp "$CODEX_WORK/agents.md.orig" "$AGENTS_DEST" 2>&1) || log_warn "Rollback of $(display_path "$AGENTS_DEST") failed: $_cx_rb_out"
                                    elif [ "$_cx_res" = "created" ]; then
                                        _cx_rb_out=$(rm -f "$AGENTS_DEST" 2>&1) || log_warn "Cleanup of invalid $(display_path "$AGENTS_DEST") failed: $_cx_rb_out"
                                    fi
                                    _cx_res="failed"
                                fi ;;
                        esac
                    fi
                    deploy_tracker_record "$_cx_res" "codex agents" "AGENTS.md"
                fi
            fi
        fi
    fi

    if [ "$DRY_RUN" = "true" ]; then
        write_summary OK "codex agents" "dry run (no files written)"
    else
        deploy_tracker_summary "codex agents"
        if [ "$_DT_FAILED" -eq 0 ] && [ "$ERRORS" -eq "$_cx_a_errs_before" ]; then
            log_ok "Codex agents: $DEPLOY_TRACKER_TEXT ($(display_path "$AGENTS_DEST"))"
        else
            log "Codex agents: $DEPLOY_TRACKER_TEXT ($(display_path "$AGENTS_DEST"))"
        fi
    fi
fi

# =========================================================================
# Step 2: Merge managed keys into ~/.codex/config.toml (via toml_config_merge)
# =========================================================================
CODEX_CONFIG_TARGET="$CODEX_DIR/config.toml"
CODEX_DEFAULTS_JSON='{"project_doc_max_bytes":65536,"features":{"multi_agent":true}}'
log "Step 2: Codex config.toml ($(display_path "$CODEX_CONFIG_TARGET"))"

URP_RC=0
resolve_user_repo_path || URP_RC=$?
CODEX_PROFILE=""
case "$URP_RC" in
    0) CODEX_PROFILE="$AITLIB_USER_REPO_PATH/profile.json" ;;
    1) log "No dotprofile -- applying managed Codex defaults to $(display_path "$CODEX_CONFIG_TARGET")" ;;
    *)
        # rc 3 (or anything else): the library already recorded the resolver
        # error once. This consequence is info, with no duplicate row.
        log "Dotprofile unresolved (resolver error above) -- $(display_path "$CODEX_CONFIG_TARGET") not merged" ;;
esac

if [ "$URP_RC" -eq 0 ] || [ "$URP_RC" -eq 1 ]; then
    toml_config_merge "$CODEX_PROFILE" "$CODEX_CONFIG_TARGET" "$DRY_RUN" "codex.config" "$CODEX_DEFAULTS_JSON" "codex config"
    _cx_line=""
    while IFS= read -r _cx_line; do
        case "$_cx_line" in
            "WARN: "*)    write_warn "codex config" "${_cx_line#WARN: }" ;;
            "CHANGED: "*)
                if [ "$TOML_CONFIG_STATUS" = "created" ] || [ "$TOML_CONFIG_STATUS" = "updated" ]; then
                    write_summary DETAIL "codex config" "${_cx_line#CHANGED: }"
                fi ;;
            "ADDED: "*)
                if [ "$TOML_CONFIG_STATUS" = "created" ] || [ "$TOML_CONFIG_STATUS" = "updated" ]; then
                    write_summary DETAIL "codex config" "${_cx_line#ADDED: }"
                fi ;;
        esac
    done <<< "${TOML_CONFIG_RESULT:-}"
    case "$TOML_CONFIG_STATUS" in
        created)
            if [ "$DRY_RUN" = "true" ]; then
                log "[DRY RUN] Would create $(display_path "$CODEX_CONFIG_TARGET")"
                write_summary OK "codex config" "dry-run: would create"
            else
                log_ok "Created: $(display_path "$CODEX_CONFIG_TARGET")"
                write_summary OK "codex config" "created"
            fi ;;
        updated)
            if [ "$DRY_RUN" = "true" ]; then
                log "[DRY RUN] Would update $(display_path "$CODEX_CONFIG_TARGET")"
                write_summary OK "codex config" "dry-run: would update"
            else
                log_ok "Updated: $(display_path "$CODEX_CONFIG_TARGET")"
                write_summary OK "codex config" "updated"
            fi ;;
        unchanged)
            log_ok "Already up to date: $(display_path "$CODEX_CONFIG_TARGET")"
            write_summary OK "codex config" "verified" ;;
        n/a)
            log "No codex.config keys to merge: $(display_path "$CODEX_CONFIG_TARGET") unchanged"
            write_summary OK "codex config" "n/a (no codex.config)" ;;
        error-*)
            write_error "codex config" "config.toml not merged" "${TOML_CONFIG_REASON:-unknown error}" ;;
        *)
            write_error "codex config" "config.toml not merged" "unexpected status: ${TOML_CONFIG_STATUS:-nothing}" ;;
    esac
fi
# --- END codex body (extracted by build-deploy) ---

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
