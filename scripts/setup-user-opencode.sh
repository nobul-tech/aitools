#!/usr/bin/env bash
# setup-user-opencode.sh -- Deploy OpenCode V2 AGENTS.md and opencode.json (macOS/Linux)
# Safe to re-run -- checks each file and skips what is already up to date.
# Platform: macOS/Linux. On Windows, use setup-user-opencode.ps1.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Does two things (only when ~/.config/opencode exists or `opencode` is on PATH --
# never creates ~/.config/opencode when OpenCode is not installed, and NEVER
# creates ~/.opencode/ or ~/.config/opencode/skills/):
#   1. Deploys ~/.config/opencode/AGENTS.md from ~/.aitools/instructions/USER.md
#      via deploy_managed_file (no adopt-back; post-write non-empty validation).
#   2. Read-then-merges ~/.config/opencode/opencode.json using strictly OpenCode V2
#      schema keys ($schema, instructions, plugins, permissions, policies -- NEVER
#      writes V1 plugin/permission/tools): ensures "~/.aitools/rules/*.md" is in
#      "instructions", strips stale managed .claude/rules* overlap entries, preserves
#      all user keys and custom instructions, warns non-destructively on legacy V1
#      keys or existing ~/.opencode/opencode.json*, backs up before overwrite, and
#      validates post-write JSON (node with POSIX python3 fallback).
#
# Relies exclusively on universal ~/.agents/skills/ (managed by setup-user-agents.sh).
#
# Managed:
#   ~/.config/opencode/AGENTS.md (from ~/.aitools/instructions/USER.md)
#   ~/.config/opencode/opencode.json managed fields: instructions ("~/.aitools/rules/*.md"
#     added; stale ~/.claude/rules/*.md, .claude/rules/*.md, ~/.claude/rules, .claude/rules
#     removed) and $schema (on fresh creation)
# Preserved / untouched:
#   ~/.config/opencode/opencode.json: all other user keys (experimental, model, provider,
#     mcp, plugins, permissions, policies, etc.), user-authored instructions, and any
#     pre-existing legacy V1 keys (warned non-destructively, never silently deleted)
#   ~/.opencode/ (NEVER created; existing ~/.opencode/opencode.json* warned non-destructively)
#   ~/.config/opencode/skills/ (NEVER created; universal ~/.agents/skills/ only)
#
# Usage: setup-user-opencode.sh [--dry-run] [--force] [--help]

# --- BEGIN opencode body (extracted by build-deploy) ---
set -euo pipefail

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-user-opencode"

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
            write_error "opencode" "bad arguments" "unknown option: $arg (see --help)"
            exit 1 ;;
    esac
done
[ "${AITOOLS_DRY_RUN:-}" = "1" ] && DRY_RUN=true
[ "${AITOOLS_FORCE:-}" = "1" ] && FORCE=true
if [ "$FORCE" = "true" ]; then export AITOOLS_FORCE=1; fi
[ "$DRY_RUN" = "true" ] && log "[DRY RUN] Preview mode -- no files will be written"

# --- Presence guard: never create ~/.config/opencode on non-OpenCode machines ---
OPENCODE_CFG_DIR="$(opencode_config_dir)"
if ! opencode_is_installed; then
    log "OpenCode not detected ($(display_path "$OPENCODE_CFG_DIR") absent and opencode not on PATH) -- skipping (not installed)"
    write_summary OK "opencode" "n/a (not installed)"
    exit 0
fi

# Create config dir if OpenCode is installed via PATH binary and dir is absent (never touches ~/.opencode)
if [ ! -d "$OPENCODE_CFG_DIR" ]; then
    if [ -e "$OPENCODE_CFG_DIR" ] || [ -L "$OPENCODE_CFG_DIR" ]; then
        write_error "opencode" "cannot create config dir" "$(display_path "$OPENCODE_CFG_DIR") exists and is not a directory"
        exit 1
    elif [ "$DRY_RUN" = "true" ]; then
        log "[DRY RUN] Would create $(display_path "$OPENCODE_CFG_DIR")"
    else
        _oc_mk_rc=0
        _oc_mk_out=$(mkdir -p "$OPENCODE_CFG_DIR" 2>&1) || _oc_mk_rc=$?
        if [ "$_oc_mk_rc" -ne 0 ] || [ ! -d "$OPENCODE_CFG_DIR" ]; then
            write_error "opencode" "cannot create config dir" "$(error_reason "${_oc_mk_out:-$(display_path "$OPENCODE_CFG_DIR") not created}" "${_oc_mk_rc:-1}")"
            exit 1
        fi
    fi
fi

OC_WORK=""
_oc_w_rc=0
OC_WORK=$(mktemp -d 2>&1) || _oc_w_rc=$?
if [ "$_oc_w_rc" -ne 0 ] || [ ! -d "$OC_WORK" ]; then
    write_error "opencode" "no work directory" "$(error_reason "$OC_WORK" "${_oc_w_rc:-1}")"
    exit 1
fi
_oc_cleanup_work() { rm -rf "$OC_WORK"; }
trap _oc_cleanup_work EXIT

# --- Non-destructive shadowing guard: warn if ~/.opencode/opencode.json* already exists ---
# OpenCode walks ancestor directories from CWD up to $HOME, so ~/.opencode/opencode.json*
# shadows ~/.config/opencode/ for every repository under ~/repos/*. NEVER create ~/.opencode/
# and NEVER silently delete user files there.
for _oc_shadow in "$HOME/.opencode/opencode.json" "$HOME/.opencode/opencode.jsonc"; do
    if [ -e "$_oc_shadow" ] || [ -L "$_oc_shadow" ]; then
        write_warn "opencode" "found $(display_path "$_oc_shadow") which shadows $(display_path "$OPENCODE_CFG_DIR") for repos under ~/repos/* -- migrate settings into $(display_path "$OPENCODE_CFG_DIR/opencode.json") and remove $(display_path "$_oc_shadow")"
    fi
done

# =========================================================================
# Step 1: Deploy ~/.config/opencode/AGENTS.md (from ~/.aitools/instructions/USER.md)
# =========================================================================
USER_MD_SRC="$HOME/.aitools/instructions/USER.md"
AGENTS_DEST="$OPENCODE_CFG_DIR/AGENTS.md"
log "Step 1: OpenCode user instructions ($(display_path "$AGENTS_DEST"))"

if [ ! -f "$USER_MD_SRC" ]; then
    log "No staged user instructions at $(display_path "$USER_MD_SRC") -- skipping AGENTS.md"
    write_summary OK "opencode agents" "n/a (no staged instructions)"
else
    deploy_tracker_init
    _oc_a_errs_before=$ERRORS
    _oc_a_content=""
    _oc_a_rc=0
    _oc_a_content=$(cat "$USER_MD_SRC" 2> "$OC_WORK/user-md.err") || _oc_a_rc=$?
    if [ "$_oc_a_rc" -ne 0 ]; then
        write_error "opencode agents" "cannot read USER.md" "$(error_reason "$(cat "$OC_WORK/user-md.err")" "$_oc_a_rc")"
        deploy_tracker_record "failed" "opencode agents" "AGENTS.md"
    elif [ ! -s "$USER_MD_SRC" ] || [ -z "$(printf '%s' "$_oc_a_content" | tr -d '[:space:]')" ]; then
        write_error "opencode agents" "validation failed: AGENTS.md" "source $(display_path "$USER_MD_SRC") is empty"
        deploy_tracker_record "failed" "opencode agents" "AGENTS.md"
    else
        _oc_a_had_existing=false
        if [ "$DRY_RUN" != "true" ] && [ -f "$AGENTS_DEST" ]; then
            _oc_a_had_existing=true
            _oc_a_orig_rc=0
            _oc_a_orig_out=$(cp "$AGENTS_DEST" "$OC_WORK/agents.md.orig" 2>&1) || _oc_a_orig_rc=$?
            if [ "$_oc_a_orig_rc" -ne 0 ]; then
                log_warn "Could not stage rollback copy of $(display_path "$AGENTS_DEST"): $(error_reason "$_oc_a_orig_out" "$_oc_a_orig_rc")"
            fi
        fi

        deploy_managed_file "$_oc_a_content" "$AGENTS_DEST" "opencode agents" "AGENTS.md" ""
        _oc_a_res="$MANAGED_FILE_RESULT"
        case "$_oc_a_res" in
            created|updated|verified|skipped|failed) ;;
            "accept & adopt")
                write_error "opencode agents" "failed: AGENTS.md" "unexpected accept & adopt (no adopt target)"
                _oc_a_res="failed" ;;
            *)
                write_error "opencode agents" "unexpected deploy result for AGENTS.md" "$_oc_a_res"
                _oc_a_res="failed" ;;
        esac

        if [ "$DRY_RUN" != "true" ]; then
            case "$_oc_a_res" in
                created|updated|verified)
                    if [ ! -f "$AGENTS_DEST" ] || [ ! -s "$AGENTS_DEST" ]; then
                        write_error "opencode agents" "validation failed: AGENTS.md" "deployed file is empty or missing"
                        if [ "$_oc_a_res" = "updated" ] && [ "$_oc_a_had_existing" = "true" ] && [ -f "$OC_WORK/agents.md.orig" ]; then
                            _oc_rb_out=$(cp "$OC_WORK/agents.md.orig" "$AGENTS_DEST" 2>&1) || log_warn "Rollback of $(display_path "$AGENTS_DEST") failed: $_oc_rb_out"
                        elif [ "$_oc_a_res" = "created" ] && [ -e "$AGENTS_DEST" ]; then
                            _oc_rb_out=$(rm -f "$AGENTS_DEST" 2>&1) || log_warn "Cleanup of invalid $(display_path "$AGENTS_DEST") failed: $_oc_rb_out"
                        fi
                        _oc_a_res="failed"
                    fi ;;
            esac
        fi

        deploy_tracker_record "$_oc_a_res" "opencode agents" "AGENTS.md"
    fi

    if [ "$DRY_RUN" = "true" ]; then
        write_summary OK "opencode agents" "dry run (no files written)"
    else
        deploy_tracker_summary "opencode agents"
        if [ "$_DT_FAILED" -eq 0 ] && [ "$ERRORS" -eq "$_oc_a_errs_before" ]; then
            log_ok "OpenCode agents: $DEPLOY_TRACKER_TEXT ($(display_path "$AGENTS_DEST"))"
        else
            log "OpenCode agents: $DEPLOY_TRACKER_TEXT ($(display_path "$AGENTS_DEST"))"
        fi
    fi
fi

# =========================================================================
# Step 2: Read-then-merge ~/.config/opencode/opencode.json (OpenCode V2)
# =========================================================================
OPENCODE_JSON="$OPENCODE_CFG_DIR/opencode.json"
OC_TAB=$(printf '\t')
log "Step 2: OpenCode V2 configuration ($(display_path "$OPENCODE_JSON"))"

_oc_runtime=""
if command -v node >/dev/null 2>&1; then
    _oc_runtime="node"
elif command -v python3 >/dev/null 2>&1; then
    _oc_runtime="python3"
fi

if [ -z "$_oc_runtime" ]; then
    write_error "opencode config" "opencode.json merge failed" "neither node nor python3 found on PATH"
else
    _oc_merged_file="$OC_WORK/opencode.json.new"
    _oc_plan_err="$OC_WORK/opencode-plan.err"
    _oc_plan_out=""
    _oc_plan_rc=0

    if [ "$_oc_runtime" = "node" ]; then
        _oc_plan_out=$(node -e '
const fs = require("fs");

const cfgPath = process.argv[1];
const outFile = process.argv[2];
const force = process.argv[3] === "true";

const SCHEMA_URL = "https://opencode.ai/config.json";
const MANAGED_INSTR = "~/.aitools/rules/*.md";
const STALE_ENTRIES = new Set([
    "~/.claude/rules/*.md",
    ".claude/rules/*.md",
    "./.claude/rules/*.md",
    "~/.claude/rules",
    ".claude/rules",
    "./.claude/rules"
]);
const V1_KEYS = ["plugin", "permission", "tools"];

function isStaleOverlap(entry) {
    const norm = entry.replace(/\\/g, "/").replace(/\/+$/, "");
    return STALE_ENTRIES.has(norm);
}

let exists = false;
let corrupt = false;
let corruptReason = "";
let parseableObject = false;
let doc = {};

try {
    const raw = fs.readFileSync(cfgPath, "utf8");
    exists = true;
    const parsed = JSON.parse(raw.replace(/^\uFEFF/, ""));
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        corrupt = true;
        corruptReason = "root is not a JSON object";
    } else {
        parseableObject = true;
        if ("instructions" in parsed && (!Array.isArray(parsed.instructions) || parsed.instructions.some(x => typeof x !== "string"))) {
            corrupt = true;
            corruptReason = "instructions is not an array of strings";
            doc = parsed;
        } else {
            doc = parsed;
        }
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

if (corrupt && force && !parseableObject) {
    doc = { "$schema": SCHEMA_URL };
}

const origV1 = V1_KEYS.filter(k => Object.prototype.hasOwnProperty.call(doc, k));
console.log("ORIGV1\t" + origV1.join(","));
if (origV1.length > 0) {
    console.log("V1WARN\t" + origV1.join(", "));
}

const hadInstrKey = parseableObject && Object.prototype.hasOwnProperty.call(doc, "instructions") && Array.isArray(doc.instructions) && !corrupt;
const oldInstr = hadInstrKey ? doc.instructions : [];

const newInstr = [];
const seen = new Set();
const stripped = [];
for (const item of oldInstr) {
    if (isStaleOverlap(item)) {
        stripped.push(item);
        continue;
    }
    if (!seen.has(item)) {
        seen.add(item);
        newInstr.push(item);
    }
}
if (!seen.has(MANAGED_INSTR)) {
    newInstr.push(MANAGED_INSTR);
}

const same = exists && !corrupt && hadInstrKey &&
    oldInstr.length === newInstr.length &&
    oldInstr.every((v, i) => v === newInstr[i]);

if (same) {
    console.log("STATUS\tunchanged\t0");
    process.exit(0);
}

console.log("DIFF\tinstructions: " + JSON.stringify(oldInstr) + " -> " + JSON.stringify(newInstr));
for (const s of stripped) {
    console.log("DIFF\tstripped stale instruction: " + s);
}
if (!hadInstrKey || !oldInstr.includes(MANAGED_INSTR)) {
    console.log("DIFF\tadded instruction: " + MANAGED_INSTR);
}

let outDoc;
if (!exists) {
    outDoc = {
        "$schema": SCHEMA_URL,
        "instructions": newInstr
    };
} else {
    outDoc = doc;
    if (corrupt && force && !Object.prototype.hasOwnProperty.call(outDoc, "$schema")) {
        outDoc["$schema"] = SCHEMA_URL;
    }
    outDoc.instructions = newInstr;
}

fs.writeFileSync(outFile, JSON.stringify(outDoc, null, 2) + "\n", "utf8");
const kind = corrupt ? "forced-corrupt" : (exists ? "update" : "create");
console.log("STATUS\t" + kind + "\t" + stripped.length);
' "$OPENCODE_JSON" "$_oc_merged_file" "$FORCE" 2>"$_oc_plan_err") || _oc_plan_rc=$?
    else
        _oc_plan_out=$(python3 -c '
import errno, json, sys

cfg_path, out_file, force_arg = sys.argv[1:4]
force = force_arg == "true"

SCHEMA_URL = "https://opencode.ai/config.json"
MANAGED_INSTR = "~/.aitools/rules/*.md"
STALE_ENTRIES = {
    "~/.claude/rules/*.md",
    ".claude/rules/*.md",
    "./.claude/rules/*.md",
    "~/.claude/rules",
    ".claude/rules",
    "./.claude/rules",
}
V1_KEYS = ["plugin", "permission", "tools"]

def is_stale_overlap(entry: str) -> bool:
    norm = entry.replace("\\", "/").rstrip("/")
    return norm in STALE_ENTRIES

exists = False
corrupt = False
corrupt_reason = ""
parseable_object = False
doc = {}

try:
    with open(cfg_path, "r", encoding="utf-8-sig") as f:
        raw = f.read()
    exists = True
    parsed = json.loads(raw)
    if not isinstance(parsed, dict):
        corrupt = True
        corrupt_reason = "root is not a JSON object"
    else:
        parseable_object = True
        if "instructions" in parsed and (not isinstance(parsed["instructions"], list) or any(not isinstance(x, str) for x in parsed["instructions"])):
            corrupt = True
            corrupt_reason = "instructions is not an array of strings"
            doc = parsed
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

if corrupt and force and not parseable_object:
    doc = {"$schema": SCHEMA_URL}

orig_v1 = [k for k in V1_KEYS if k in doc]
print("ORIGV1\t" + ",".join(orig_v1))
if orig_v1:
    print("V1WARN\t" + ", ".join(orig_v1))

had_instr_key = parseable_object and ("instructions" in doc) and isinstance(doc["instructions"], list) and not corrupt
old_instr = doc["instructions"] if had_instr_key else []

new_instr = []
seen = set()
stripped = []
for item in old_instr:
    if is_stale_overlap(item):
        stripped.append(item)
        continue
    if item not in seen:
        seen.add(item)
        new_instr.append(item)
if MANAGED_INSTR not in seen:
    new_instr.append(MANAGED_INSTR)

same = exists and not corrupt and had_instr_key and old_instr == new_instr
if same:
    print("STATUS\tunchanged\t0")
    sys.exit(0)

print("DIFF\tinstructions: " + json.dumps(old_instr, ensure_ascii=False) + " -> " + json.dumps(new_instr, ensure_ascii=False))
for s in stripped:
    print("DIFF\tstripped stale instruction: " + s)
if not had_instr_key or MANAGED_INSTR not in old_instr:
    print("DIFF\tadded instruction: " + MANAGED_INSTR)

if not exists:
    out_doc = {
        "$schema": SCHEMA_URL,
        "instructions": new_instr,
    }
else:
    out_doc = doc
    if corrupt and force and "$schema" not in out_doc:
        out_doc["$schema"] = SCHEMA_URL
    out_doc["instructions"] = new_instr

with open(out_file, "w", encoding="utf-8", newline="\n") as outf:
    json.dump(out_doc, outf, indent=2, ensure_ascii=False)
    outf.write("\n")

kind = "forced-corrupt" if corrupt else ("update" if exists else "create")
print("STATUS\t" + kind + "\t" + str(len(stripped)))
' "$OPENCODE_JSON" "$_oc_merged_file" "$FORCE" 2>"$_oc_plan_err") || _oc_plan_rc=$?
    fi

    if [ -s "$_oc_plan_err" ]; then
        while IFS= read -r _oc_el; do
            [ -n "$_oc_el" ] && log_detail "opencode.json plan: $_oc_el"
        done < "$_oc_plan_err"
    fi

    if [ "$_oc_plan_rc" -ne 0 ]; then
        write_error "opencode config" "opencode.json merge failed" "$(error_reason "$(cat "$_oc_plan_err")" "$_oc_plan_rc")"
    else
        _oc_status=""
        _oc_arg=""
        _oc_orig_v1=""
        while IFS= read -r _oc_pl; do
            [ -n "$_oc_pl" ] || continue
            case "$_oc_pl" in
                "ORIGV1$OC_TAB"*)
                    _oc_orig_v1="${_oc_pl#ORIGV1"$OC_TAB"}" ;;
                "V1WARN$OC_TAB"*)
                    _oc_v1_list="${_oc_pl#V1WARN"$OC_TAB"}"
                    write_warn "opencode config" "legacy OpenCode V1 key(s) found in $(display_path "$OPENCODE_JSON"): ${_oc_v1_list} -- migrate to V2 keys (plugins, permissions, policies)" ;;
                "DIFF$OC_TAB"*)
                    log_detail "opencode.json: ${_oc_pl#DIFF"$OC_TAB"}" ;;
                "STATUS$OC_TAB"*)
                    _oc_sr="${_oc_pl#STATUS"$OC_TAB"}"
                    _oc_status="${_oc_sr%%"$OC_TAB"*}"
                    _oc_arg="${_oc_sr#*"$OC_TAB"}" ;;
            esac
        done <<< "$_oc_plan_out"

        case "$_oc_status" in
            corrupt)
                write_error "opencode config" "invalid opencode.json" "$(display_path "$OPENCODE_JSON") is invalid JSON ($_oc_arg) -- fix it or re-run with --force" ;;
            unchanged)
                if [ "$DRY_RUN" = "true" ]; then
                    log "[DRY RUN] $(display_path "$OPENCODE_JSON") already up to date"
                    write_summary OK "opencode config" "dry run (no files written)"
                else
                    write_summary DETAIL "opencode config" "instructions: ~/.aitools/rules/*.md"
                    log_ok "OpenCode opencode.json verified ($(display_path "$OPENCODE_JSON"))"
                    write_summary OK "opencode config" "verified"
                fi ;;
            create|update|forced-corrupt)
                if [ "$DRY_RUN" = "true" ]; then
                    log "[DRY RUN] Would write $(display_path "$OPENCODE_JSON")"
                    write_summary OK "opencode config" "dry run (no files written)"
                else
                    _oc_had_existing=false
                    _oc_rollback_copy=""
                    if [ -f "$OPENCODE_JSON" ]; then
                        _oc_had_existing=true
                        _oc_orig_rc=0
                        _oc_orig_out=$(cp "$OPENCODE_JSON" "$OC_WORK/opencode.json.orig" 2>&1) || _oc_orig_rc=$?
                        if [ "$_oc_orig_rc" -eq 0 ] && [ -f "$OC_WORK/opencode.json.orig" ]; then
                            _oc_rollback_copy="$OC_WORK/opencode.json.orig"
                        else
                            log_warn "Could not stage rollback copy of $(display_path "$OPENCODE_JSON"): $(error_reason "$_oc_orig_out" "${_oc_orig_rc:-1}")"
                        fi
                        if [ "$_oc_status" = "forced-corrupt" ]; then
                            write_warn "opencode config" "overwriting invalid $(display_path "$OPENCODE_JSON") (--force; backup kept)"
                        fi
                        backup_file "$OPENCODE_JSON"
                    fi

                    _oc_tmp_target="${OPENCODE_JSON}.tmp.$$"
                    _oc_wr_rc=0
                    _oc_wr_out=$(cp "$_oc_merged_file" "$_oc_tmp_target" 2>&1) || _oc_wr_rc=$?
                    if [ "$_oc_wr_rc" -eq 0 ]; then
                        _oc_wr_out=$(mv -f "$_oc_tmp_target" "$OPENCODE_JSON" 2>&1) || _oc_wr_rc=$?
                    fi
                    if [ "$_oc_wr_rc" -ne 0 ]; then
                        if [ -e "$_oc_tmp_target" ] || [ -L "$_oc_tmp_target" ]; then
                            _oc_rmt_out=$(rm -f "$_oc_tmp_target" 2>&1) || log_warn "Could not remove temp file $_oc_tmp_target: $_oc_rmt_out"
                        fi
                        write_error "opencode config" "cannot write opencode.json" "$(error_reason "$_oc_wr_out" "$_oc_wr_rc")"
                    else
                        # Post-write JSON validation: valid object, instructions array has
                        # ~/.aitools/rules/*.md with no stale .claude/rules* overlap, and no
                        # new V1 keys (plugin/permission/tools) were introduced.
                        _oc_val_rc=0
                        _oc_val_out=""
                        if [ "$_oc_runtime" = "node" ]; then
                            _oc_val_out=$(node -e '
const fs = require("fs");
const raw = fs.readFileSync(process.argv[1], "utf8");
const allowedV1 = new Set((process.argv[2] || "").split(",").filter(Boolean));
if (!raw.trim()) { console.error("file is empty"); process.exit(1); }
const d = JSON.parse(raw.replace(/^\uFEFF/, ""));
if (!d || typeof d !== "object" || Array.isArray(d)) { console.error("not a JSON object"); process.exit(1); }
if (!Array.isArray(d.instructions) || d.instructions.some(x => typeof x !== "string")) { console.error("instructions must be an array of strings"); process.exit(1); }
if (!d.instructions.includes("~/.aitools/rules/*.md")) { console.error("missing ~/.aitools/rules/*.md in instructions"); process.exit(1); }
const stale = new Set(["~/.claude/rules/*.md", ".claude/rules/*.md", "./.claude/rules/*.md", "~/.claude/rules", ".claude/rules", "./.claude/rules"]);
for (const x of d.instructions) {
    if (stale.has(x.replace(/\\/g, "/").replace(/\/+$/, ""))) {
        console.error("stale .claude/rules entry still present: " + x);
        process.exit(1);
    }
}
for (const k of ["plugin", "permission", "tools"]) {
    if (Object.prototype.hasOwnProperty.call(d, k) && !allowedV1.has(k)) {
        console.error("unexpected V1 key introduced: " + k);
        process.exit(1);
    }
}
' "$OPENCODE_JSON" "$_oc_orig_v1" 2>&1) || _oc_val_rc=$?
                        else
                            _oc_val_out=$(python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8-sig") as f:
    raw = f.read()
allowed_v1 = {k for k in (sys.argv[2] or "").split(",") if k}
if not raw.strip():
    sys.stderr.write("file is empty\n")
    sys.exit(1)
d = json.loads(raw)
if not isinstance(d, dict):
    sys.stderr.write("not a JSON object\n")
    sys.exit(1)
ins = d.get("instructions")
if not isinstance(ins, list) or any(not isinstance(x, str) for x in ins):
    sys.stderr.write("instructions must be an array of strings\n")
    sys.exit(1)
if "~/.aitools/rules/*.md" not in ins:
    sys.stderr.write("missing ~/.aitools/rules/*.md in instructions\n")
    sys.exit(1)
stale = {"~/.claude/rules/*.md", ".claude/rules/*.md", "./.claude/rules/*.md", "~/.claude/rules", ".claude/rules", "./.claude/rules"}
for x in ins:
    if x.replace("\\", "/").rstrip("/") in stale:
        sys.stderr.write("stale .claude/rules entry still present: " + x + "\n")
        sys.exit(1)
for k in ("plugin", "permission", "tools"):
    if k in d and k not in allowed_v1:
        sys.stderr.write("unexpected V1 key introduced: " + k + "\n")
        sys.exit(1)
' "$OPENCODE_JSON" "$_oc_orig_v1" 2>&1) || _oc_val_rc=$?
                        fi

                        if [ "$_oc_val_rc" -ne 0 ]; then
                            if [ "$_oc_had_existing" = "true" ] && [ -n "$_oc_rollback_copy" ]; then
                                _oc_rb_out=$(cp "$_oc_rollback_copy" "$OPENCODE_JSON" 2>&1) || log_warn "Rollback of $(display_path "$OPENCODE_JSON") failed: $_oc_rb_out"
                            elif [ "$_oc_had_existing" != "true" ]; then
                                _oc_rb_out=$(rm -f "$OPENCODE_JSON" 2>&1) || log_warn "Cleanup of invalid $(display_path "$OPENCODE_JSON") failed: $_oc_rb_out"
                            fi
                            write_error "opencode config" "validation failed: opencode.json" "$(error_reason "$_oc_val_out" "$_oc_val_rc")"
                        else
                            write_summary DETAIL "opencode config" "instructions: ~/.aitools/rules/*.md"
                            if [ "${_oc_arg:-0}" -gt 0 ]; then
                                write_summary DETAIL "opencode config" "stripped ${_oc_arg} stale .claude/rules entry(s)"
                            fi
                            _oc_verb="updated"
                            if [ "$_oc_status" = "create" ]; then _oc_verb="created"; fi
                            log_ok "OpenCode opencode.json ${_oc_verb} ($(display_path "$OPENCODE_JSON"))"
                            write_summary OK "opencode config" "$_oc_verb"
                        fi
                    fi
                fi ;;
            *)
                write_error "opencode config" "unexpected opencode.json merge status" "${_oc_status:-empty}" ;;
        esac
    fi
fi
# --- END opencode body (extracted by build-deploy) ---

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
