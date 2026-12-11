#!/usr/bin/env bash
# sync-vendored-skills.sh -- Sync verbatim upstream vendored skills into shared/skills/
#
# Purpose: Download the pinned upstream release tag(s) listed in
# scripts/vendored-skills.json into a fresh empty temp directory and copy each
# manifest-listed skill directory verbatim (including references/ subdirs) into
# shared/skills/. Removes stale files inside manifest-listed skill directories
# only; never touches companion skills (e.g. chrome-devtools-aitools) or any
# other directory under shared/skills/.
#
# Safe to re-run: idempotent; skips writing unchanged skill directories.
# Platform: macOS/Linux (POSIX OS guard below). Bash 3.2 compatible.
# Registry metadata: managed via the /tool-registry skill.
#
# Usage:
#   bash scripts/sync-vendored-skills.sh [options]
#
# Options:
#   --check              Verify shared/skills/ matches upstream (exit 0 clean, 1 drift)
#   --dry-run            Show what would be added/updated/verified without writing
#   --tag <tag>          Override the pinned release tag from the manifest
#   --source-dir <dir>   Use a local extracted directory instead of downloading
#   --source <id>        Filter to a single source id from the manifest
#   --manifest <path>    Override manifest path (default: scripts/vendored-skills.json)
#   --target-dir <dir>   Override target skills dir (default: shared/skills)
#   -h, --help           Show this help message and exit 0

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=scripts/aitools-lib.sh
source "$SCRIPT_DIR/aitools-lib.sh"
logging_init "sync-vendored-skills"

# OS guard: macOS/Linux only
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. Run on macOS/Linux to sync vendored skills."
        exit 1 ;;
esac

usage() {
    printf '%s\n' \
        "Usage: bash scripts/sync-vendored-skills.sh [options]" \
        "" \
        "Sync verbatim upstream vendored skills listed in scripts/vendored-skills.json" \
        "into shared/skills/ (preserving references/ subdirs, pruning stale files inside" \
        "manifest-listed skill dirs only, leaving all other skills untouched)." \
        "" \
        "Options:" \
        "  --check              Compare shared/skills/ against upstream; exit 0 if identical, 1 if drifted" \
        "  --dry-run            Report planned changes without modifying shared/skills/" \
        "  --tag <tag>          Override the pinned upstream git tag" \
        "  --source-dir <dir>   Read upstream skills from a local directory (offline testing)" \
        "  --source <id>        Operate on a single source id from the manifest" \
        "  --manifest <path>    Path to vendored-skills.json (default: scripts/vendored-skills.json)" \
        "  --target-dir <dir>   Target skills directory (default: shared/skills)" \
        "  -h, --help           Show this help and exit"
}

MODE="sync"
TAG_OVERRIDE=""
SOURCE_DIR_OVERRIDE=""
SOURCE_ID_FILTER=""
MANIFEST_PATH="$SCRIPT_DIR/vendored-skills.json"
TARGET_DIR="$REPO_ROOT/shared/skills"

while [ $# -gt 0 ]; do
    case "$1" in
        --check)
            MODE="check"
            shift ;;
        --dry-run)
            if [ "$MODE" = "check" ]; then
                log_error "Cannot combine --check and --dry-run"
                exit 1
            fi
            MODE="dry-run"
            shift ;;
        --tag)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                log_error "--tag requires a non-empty value"
                exit 1
            fi
            TAG_OVERRIDE="$2"
            shift 2 ;;
        --source-dir)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                log_error "--source-dir requires a directory path"
                exit 1
            fi
            SOURCE_DIR_OVERRIDE="$2"
            shift 2 ;;
        --source)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                log_error "--source requires a source id"
                exit 1
            fi
            SOURCE_ID_FILTER="$2"
            shift 2 ;;
        --manifest)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                log_error "--manifest requires a file path"
                exit 1
            fi
            MANIFEST_PATH="$2"
            shift 2 ;;
        --target-dir)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                log_error "--target-dir requires a directory path"
                exit 1
            fi
            TARGET_DIR="$2"
            shift 2 ;;
        -h|--help)
            usage
            exit 0 ;;
        *)
            log_error "Unknown option: $1 (use --help for usage)"
            exit 1 ;;
    esac
done

if [ ! -f "$MANIFEST_PATH" ]; then
    log_error "Manifest not found: $MANIFEST_PATH"
    exit 1
fi

if [ ! -d "$TARGET_DIR" ]; then
    if [ "$MODE" = "sync" ]; then
        mkdir -p "$TARGET_DIR"
    else
        log_error "Target skills directory not found: $TARGET_DIR"
        exit 1
    fi
fi

if [ -n "$SOURCE_DIR_OVERRIDE" ] && [ ! -d "$SOURCE_DIR_OVERRIDE" ]; then
    log_error "Source directory not found: $SOURCE_DIR_OVERRIDE"
    exit 1
fi

# Choose JSON parser: node preferred, python3 fallback
JSON_RUNNER=""
if command -v node >/dev/null 2>&1; then
    JSON_RUNNER="node"
elif command -v python3 >/dev/null 2>&1; then
    JSON_RUNNER="python3"
else
    log_error "Neither node nor python3 found on PATH -- required to parse $MANIFEST_PATH"
    exit 1
fi

# Fresh empty temp directory for downloads/extraction/staging; cleaned up on EXIT.
# Untrusted download rule: never execute anything inside WORK_DIR.
WORK_DIR="$(mktemp -d)"
cleanup() {
    if [ -n "${WORK_DIR:-}" ] && [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

# Parse manifest into tab-separated records:
#   id<TAB>repo<TAB>tag<TAB>skillsPath<TAB>comma-separated-skills
MANIFEST_TSV="$WORK_DIR/sources.tsv"
parse_rc=0
if [ "$JSON_RUNNER" = "node" ]; then
    node -e '
const fs = require("fs");
const manifestPath = process.argv[1];
const filterId = process.argv[2] || "";
const data = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
if (!data || !Array.isArray(data.sources) || data.sources.length === 0) {
    console.error("Manifest missing non-empty sources array");
    process.exit(1);
}
const matched = filterId ? data.sources.filter(s => s.id === filterId) : data.sources;
if (matched.length === 0) {
    console.error("No source matched id: " + filterId);
    process.exit(1);
}
for (const src of matched) {
    if (!src.id || !src.repo || !src.tag || !src.skillsPath || !Array.isArray(src.skills) || src.skills.length === 0) {
        console.error("Invalid source entry in manifest: " + JSON.stringify(src.id || "<unnamed>"));
        process.exit(1);
    }
    if (typeof src.skillsPath !== "string" || src.skillsPath.startsWith("/") || src.skillsPath.split("/").includes("..")) {
        console.error("Invalid skillsPath in manifest: " + String(src.skillsPath));
        process.exit(1);
    }
    for (const sk of src.skills) {
        if (typeof sk !== "string" || !sk || sk.includes("/") || sk.includes("..")) {
            console.error("Invalid skill name in manifest: " + String(sk));
            process.exit(1);
        }
    }
    process.stdout.write([src.id, src.repo, src.tag, src.skillsPath, src.skills.join(",")].join("\t") + "\n");
}
' "$MANIFEST_PATH" "$SOURCE_ID_FILTER" > "$MANIFEST_TSV" || parse_rc=$?
else
    python3 -c '
import json, sys
manifest_path = sys.argv[1]
filter_id = sys.argv[2]
with open(manifest_path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
sources = data.get("sources") if isinstance(data, dict) else None
if not isinstance(sources, list) or not sources:
    sys.stderr.write("Manifest missing non-empty sources array\n")
    sys.exit(1)
matched = [s for s in sources if s.get("id") == filter_id] if filter_id else sources
if not matched:
    sys.stderr.write("No source matched id: " + filter_id + "\n")
    sys.exit(1)
for src in matched:
    sid = src.get("id")
    repo = src.get("repo")
    tag = src.get("tag")
    spath = src.get("skillsPath")
    skills = src.get("skills")
    if not (sid and repo and tag and spath and isinstance(skills, list) and skills):
        sys.stderr.write("Invalid source entry in manifest: " + str(sid) + "\n")
        sys.exit(1)
    if not isinstance(spath, str) or spath.startswith("/") or ".." in spath.split("/"):
        sys.stderr.write("Invalid skillsPath in manifest: " + str(spath) + "\n")
        sys.exit(1)
    for sk in skills:
        if not isinstance(sk, str) or not sk or "/" in sk or ".." in sk:
            sys.stderr.write("Invalid skill name in manifest: " + str(sk) + "\n")
            sys.exit(1)
    sys.stdout.write("\t".join([sid, repo, tag, spath, ",".join(skills)]) + "\n")
' "$MANIFEST_PATH" "$SOURCE_ID_FILTER" > "$MANIFEST_TSV" || parse_rc=$?
fi

if [ "$parse_rc" -ne 0 ]; then
    log_error "Failed to parse manifest: $MANIFEST_PATH"
    exit 1
fi

SOURCE_COUNT="$(wc -l < "$MANIFEST_TSV" | tr -d ' ')"
if [ "$SOURCE_COUNT" -gt 1 ] && { [ -n "$TAG_OVERRIDE" ] || [ -n "$SOURCE_DIR_OVERRIDE" ]; }; then
    log_error "--tag and --source-dir require a single source; pass --source <id> to select one"
    exit 1
fi

ADDED_COUNT=0
UPDATED_COUNT=0
VERIFIED_COUNT=0
DRIFT_COUNT=0

# fetch_source_dir ID REPO TAG SKILLS_PATH OUT_FILE
# Resolves upstream skills directory and writes its absolute path to OUT_FILE.
resolve_upstream_skills_dir() {
    local src_id="$1"
    local repo="$2"
    local tag="$3"
    local skills_path="$4"
    local out_file="$5"

    if [ -n "$SOURCE_DIR_OVERRIDE" ]; then
        local abs_override
        abs_override="$(cd "$SOURCE_DIR_OVERRIDE" && pwd)"
        if [ -d "$abs_override/$skills_path" ]; then
            printf '%s\n' "$abs_override/$skills_path" > "$out_file"
            return 0
        fi
        printf '%s\n' "$abs_override" > "$out_file"
        return 0
    fi

    if ! command -v curl >/dev/null 2>&1; then
        log_error "curl not found on PATH -- required to download upstream archive"
        return 1
    fi
    if ! command -v tar >/dev/null 2>&1; then
        log_error "tar not found on PATH -- required to extract upstream archive"
        return 1
    fi

    local src_work="$WORK_DIR/src-${src_id}"
    local dl_dir="$src_work/download"
    local extract_dir="$src_work/extract"
    mkdir -p "$dl_dir" "$extract_dir"

    local tarball="$dl_dir/archive.tar.gz"
    local url="https://github.com/${repo}/archive/refs/tags/${tag}.tar.gz"
    log "Downloading ${repo} tag ${tag}"
    log_detail "tarball url: $url"

    local curl_out=""
    local curl_rc=0
    curl_out="$(curl -fsSL "$url" -o "$tarball" 2>&1)" || curl_rc=$?
    if [ "$curl_rc" -ne 0 ]; then
        log_error "Failed to download ${url} (exit ${curl_rc}): ${curl_out}"
        return 1
    fi

    if [ ! -s "$tarball" ]; then
        log_error "Downloaded archive is empty: ${url}"
        return 1
    fi

    local tar_out=""
    local tar_rc=0
    tar_out="$(tar -xzf "$tarball" -C "$extract_dir" 2>&1)" || tar_rc=$?
    if [ "$tar_rc" -ne 0 ]; then
        log_error "Failed to extract archive for ${repo}@${tag} (exit ${tar_rc}): ${tar_out}"
        return 1
    fi

    local top_dir=""
    local entry=""
    for entry in "$extract_dir"/*; do
        if [ -d "$entry" ]; then
            if [ -n "$top_dir" ]; then
                log_error "Unexpected multiple top-level directories in archive for ${repo}@${tag}"
                return 1
            fi
            top_dir="$entry"
        fi
    done

    if [ -z "$top_dir" ]; then
        log_error "Archive for ${repo}@${tag} contained no top-level directory"
        return 1
    fi

    local candidate="$top_dir/$skills_path"
    if [ ! -d "$candidate" ]; then
        log_error "Expected skills directory not found in archive: ${skills_path}"
        return 1
    fi

    printf '%s\n' "$candidate" > "$out_file"
    return 0
}

sync_one_skill() {
    local skill="$1"
    local src_dir="$2"
    local dst_dir="$3"
    local tag_label="$4"

    local diff_out=""
    local diff_rc=0

    if [ "$MODE" = "check" ]; then
        if [ ! -d "$dst_dir" ]; then
            log_warn "drift: $skill missing in $TARGET_DIR"
            DRIFT_COUNT=$((DRIFT_COUNT + 1))
            return 0
        fi
        diff_out="$(diff -rq "$src_dir" "$dst_dir" 2>&1)" || diff_rc=$?
        if [ "$diff_rc" -eq 0 ]; then
            log_ok "verified: $skill ($tag_label)"
            VERIFIED_COUNT=$((VERIFIED_COUNT + 1))
        elif [ "$diff_rc" -eq 1 ]; then
            log_warn "drift: $skill differs from $tag_label"
            log_detail "$diff_out"
            DRIFT_COUNT=$((DRIFT_COUNT + 1))
        else
            log_error "diff failed for $skill (exit $diff_rc): $diff_out"
        fi
        return 0
    fi

    if [ "$MODE" = "dry-run" ]; then
        if [ ! -d "$dst_dir" ]; then
            log "dry-run: would add $skill ($tag_label)"
            ADDED_COUNT=$((ADDED_COUNT + 1))
            return 0
        fi
        diff_out="$(diff -rq "$src_dir" "$dst_dir" 2>&1)" || diff_rc=$?
        if [ "$diff_rc" -eq 0 ]; then
            log_ok "dry-run: $skill unchanged ($tag_label)"
            VERIFIED_COUNT=$((VERIFIED_COUNT + 1))
        elif [ "$diff_rc" -eq 1 ]; then
            log "dry-run: would update $skill ($tag_label)"
            log_detail "$diff_out"
            UPDATED_COUNT=$((UPDATED_COUNT + 1))
        else
            log_error "diff failed for $skill (exit $diff_rc): $diff_out"
        fi
        return 0
    fi

    # MODE=sync
    local existed=false
    if [ -d "$dst_dir" ]; then
        existed=true
        diff_out="$(diff -rq "$src_dir" "$dst_dir" 2>&1)" || diff_rc=$?
        if [ "$diff_rc" -eq 0 ]; then
            log_ok "verified: $skill ($tag_label)"
            VERIFIED_COUNT=$((VERIFIED_COUNT + 1))
            return 0
        elif [ "$diff_rc" -gt 1 ]; then
            log_error "diff failed for $skill (exit $diff_rc): $diff_out"
            return 1
        fi
        log_detail "updating $skill diff: $diff_out"
    fi

    local stage_dir="$WORK_DIR/stage-${skill}"
    rm -rf "$stage_dir"
    mkdir -p "$stage_dir"
    cp -R "$src_dir/." "$stage_dir/"

    if [ ! -s "$stage_dir/SKILL.md" ]; then
        log_error "Staged skill missing non-empty SKILL.md: $skill"
        return 1
    fi

    # Replace ONLY this manifest-listed skill directory safely (stage beside target,
    # swap old -> backup, new -> target, restore backup on failure, prune stale files)
    local tmp_dst="${dst_dir}.sync-tmp.$$"
    local old_bak="${dst_dir}.sync-old.$$"
    rm -rf "$tmp_dst" "$old_bak"
    mkdir -p "$tmp_dst"
    if ! cp -R "$stage_dir/." "$tmp_dst/"; then
        rm -rf "$tmp_dst"
        log_error "Failed to stage replacement directory for $skill"
        return 1
    fi
    if [ -d "$dst_dir" ]; then
        if ! mv "$dst_dir" "$old_bak"; then
            rm -rf "$tmp_dst"
            log_error "Failed to move existing $skill aside before swap"
            return 1
        fi
    fi
    if ! mv "$tmp_dst" "$dst_dir"; then
        if [ -d "$old_bak" ]; then
            mv "$old_bak" "$dst_dir" || log_warn "Could not restore previous $skill from $old_bak"
        fi
        rm -rf "$tmp_dst"
        log_error "Failed to move staged $skill into place"
        return 1
    fi
    if [ -d "$old_bak" ]; then
        rm -rf "$old_bak"
    fi

    # Post-write verification
    local verify_out=""
    local verify_rc=0
    verify_out="$(diff -rq "$src_dir" "$dst_dir" 2>&1)" || verify_rc=$?
    if [ "$verify_rc" -ne 0 ]; then
        log_error "Post-sync verification failed for $skill (exit $verify_rc): $verify_out"
        return 1
    fi

    if [ "$existed" = true ]; then
        log_ok "updated: $skill ($tag_label)"
        UPDATED_COUNT=$((UPDATED_COUNT + 1))
    else
        log_ok "added: $skill ($tag_label)"
        ADDED_COUNT=$((ADDED_COUNT + 1))
    fi
    return 0
}

TAB_CHAR="$(printf '\t')"
while IFS="$TAB_CHAR" read -r src_id src_repo src_tag src_skills_path src_skills_csv; do
    [ -n "$src_id" ] || continue
    effective_tag="$src_tag"
    if [ -n "$TAG_OVERRIDE" ]; then
        effective_tag="$TAG_OVERRIDE"
    fi

    resolved_path_file="$WORK_DIR/upstream-${src_id}.path"
    if ! resolve_upstream_skills_dir "$src_id" "$src_repo" "$effective_tag" "$src_skills_path" "$resolved_path_file"; then
        continue
    fi
    upstream_skills_dir=""
    IFS= read -r upstream_skills_dir < "$resolved_path_file"

    # Pre-flight validate all manifest-listed skills exist in upstream before touching target
    skills_list_file="$WORK_DIR/skills-${src_id}.list"
    printf '%s\n' "$src_skills_csv" | tr ',' '\n' > "$skills_list_file"

    preflight_ok=true
    while IFS= read -r sk; do
        [ -n "$sk" ] || continue
        if [ ! -f "$upstream_skills_dir/$sk/SKILL.md" ]; then
            log_error "Upstream source ${src_repo}@${effective_tag} missing expected skill: ${sk}/SKILL.md"
            preflight_ok=false
        fi
    done < "$skills_list_file"

    if [ "$preflight_ok" = false ]; then
        continue
    fi

    tag_label="${src_repo}@${effective_tag}"
    if [ -n "$SOURCE_DIR_OVERRIDE" ]; then
        tag_label="local:${SOURCE_DIR_OVERRIDE}"
    fi

    while IFS= read -r sk; do
        [ -n "$sk" ] || continue
        if ! sync_one_skill "$sk" "$upstream_skills_dir/$sk" "$TARGET_DIR/$sk" "$tag_label"; then
            log_detail "sync_one_skill failed for $sk (error already recorded)"
        fi
    done < "$skills_list_file"
done < "$MANIFEST_TSV"

if [ "$MODE" = "check" ]; then
    if [ "$ERRORS" -gt 0 ]; then
        log_error "Vendored skills check failed with $ERRORS error(s)"
        exit 1
    elif [ "$DRIFT_COUNT" -gt 0 ]; then
        log_error "Vendored skills drift detected in $DRIFT_COUNT skill(s) -- run: bash scripts/sync-vendored-skills.sh"
        exit 1
    fi
    log_ok "All $VERIFIED_COUNT vendored skill(s) match upstream ($WARNINGS warning(s))"
    exit 0
fi

if [ "$ERRORS" -gt 0 ]; then
    log_error "Completed with $ERRORS error(s) and $WARNINGS warning(s)"
    exit 1
elif [ "$WARNINGS" -gt 0 ]; then
    log_warn "Completed with $WARNINGS warning(s) (added=$ADDED_COUNT updated=$UPDATED_COUNT verified=$VERIFIED_COUNT)"
else
    log_ok "Completed cleanly (added=$ADDED_COUNT updated=$UPDATED_COUNT verified=$VERIFIED_COUNT)"
fi
exit 0
