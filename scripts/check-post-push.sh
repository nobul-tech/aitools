#!/usr/bin/env bash
# check-post-push.sh -- automated post-push checklist for aitools
# Usage: bash scripts/check-post-push.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=scripts/check-lib.sh
source "$SCRIPT_DIR/check-lib.sh"
# shellcheck source=scripts/init-logging.sh
source "$SCRIPT_DIR/init-logging.sh"

# OS guard: use .ps1 on Windows
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use check-post-push.ps1."
        exit 1 ;;
esac

resolve_config
check_log_init "post-push"

EXTENSIVE=true

cd "$REPO_ROOT"

echo ""
echo "${BOLD}=== POST-PUSH CHECKLIST ===${RESET}"
if $EXTENSIVE; then echo "  (extensive mode)"; fi
echo ""

# ===================================================================
# ALWAYS TIER (steps 1-5)
# ===================================================================

# ---------------------------------------------------------------------------
# 1. Verify push landed
# ---------------------------------------------------------------------------
git fetch origin main --quiet 2>/dev/null || true
local_head=$(git rev-parse HEAD 2>/dev/null)
remote_head=$(git rev-parse origin/main 2>/dev/null)
if [ "$local_head" = "$remote_head" ]; then
    short=$(git log --oneline -1 HEAD)
    step_pass "1" "Verify push landed" "$short"
else
    step_fail "1" "Verify push landed" "HEAD != origin/main"
fi

# ---------------------------------------------------------------------------
# 2. Smoke-test deploy scripts (retired)
# ---------------------------------------------------------------------------
# Retired (incident #176): the step ran bash -n on the aitools deploy/*.sh, which
# is frozen (build-deploy.sh writes the dotprofile deploy/ since 2c0fd32), so it
# proved nothing about the generated scripts. check-pre-push step 7 runs on every
# push (commander, 2026-10-26): it rebuilds into a temporary copy of the
# dotprofile under a temporary HOME (build-deploy parses every generated .ps1
# when pwsh is installed) and dry-runs the resolver consumers. No step reads the
# aitools deploy/; the number stays so outputs stay stable.
step_skip "2" "Smoke-test deploy scripts" "retired: check-pre-push step 7 rebuilds into a temp dotprofile copy"

# ---------------------------------------------------------------------------
# 3. MCP config integrity
# ---------------------------------------------------------------------------
claude_json="$HOME/.claude.json"
cursor_mcp="$HOME/.cursor/mcp.json"
mcp_ok=true

for cfg in "$claude_json" "$cursor_mcp"; do
    if [ ! -f "$cfg" ]; then
        echo "      missing: $cfg"
        mcp_ok=false
        continue
    fi
    if ! grep -q 'chrome-devtools' "$cfg" 2>/dev/null; then
        echo "      chrome-devtools missing in $(basename "$cfg")"
        mcp_ok=false
    fi
    if ! grep -q 'isolated' "$cfg" 2>/dev/null; then
        echo "      --isolated missing in $(basename "$cfg")"
        mcp_ok=false
    fi
done
if $mcp_ok; then
    step_pass "3" "MCP config integrity"
else
    step_fail "3" "MCP config integrity" "see details above"
fi

# ---------------------------------------------------------------------------
# 4. CLI entry point + version
# ---------------------------------------------------------------------------
aitools_version=$(bash "$SCRIPT_DIR/aitools" --version 2>/dev/null || echo "FAILED")
tag_version=$(git describe --tags --match "v*" --abbrev=0 2>/dev/null || echo "none")
if [ "$aitools_version" != "FAILED" ]; then
    step_pass "4" "CLI entry point + version" "$aitools_version (tag: $tag_version)"
else
    step_fail "4" "CLI entry point + version" "aitools --version failed"
fi

# ---------------------------------------------------------------------------
# 5. Session archive readiness
# ---------------------------------------------------------------------------
settings_file="$HOME/.claude/settings.json"
hook_present=false
if [ -f "$settings_file" ] && grep -qE 'session-archive|dispatch\.py.*--event[[:space:]]+SessionEnd' "$settings_file" 2>/dev/null; then
    hook_present=true
fi

if $hook_present; then
    if [ -z "$USER_REPO_PATH" ] || [ ! -d "$USER_REPO_PATH" ]; then
        step_warn "5" "Session archive readiness" "hook present but userRepoPath missing -- run aitools user init"
    elif [ "$USER_REPO_VIA" != "config" ]; then
        # ait-harvest.py archives only to config.json userRepoPath (check-lib resolve_config)
        step_warn "5" "Session archive readiness" "dotprofile found via $USER_REPO_VIA, not config.json -- sessions not archived; run aitools user init"
    else
        sessions_dir="$USER_REPO_PATH/sessions"
        if [ ! -d "$sessions_dir" ]; then
            step_warn "5" "Session archive readiness" "hook configured but sessions/ dir missing -- hook may have never fired"
        else
            # Check for .jsonl files and recency
            # Use find + stat (macOS) or find + stat (Linux) — find -printf is GNU-only
            newest=""
            while IFS= read -r -d '' jf; do
                mtime=$(get_mtime "$jf")
                if [ -z "$newest" ] || [ "$mtime" -gt "$newest" ]; then
                    newest="$mtime"
                fi
            done < <(find "$sessions_dir" -name '*.jsonl' -type f -print0 2>/dev/null || true)
            if [ -z "$newest" ]; then
                step_warn "5" "Session archive readiness" "sessions/ exists but has no .jsonl files -- hook may be failing silently"
            else
                # Check if newest file is within last 7 days (604800 seconds)
                now=$(date +%s)
                age=$(( now - newest ))
                if [ "$age" -gt 604800 ]; then
                    days_ago=$(( age / 86400 ))
                    step_warn "5" "Session archive readiness" "last archive is ${days_ago}d old -- hook may have stopped working"
                else
                    file_count=$(find "$sessions_dir" -name '*.jsonl' -type f 2>/dev/null | wc -l | tr -d ' ')
                    step_pass "5" "Session archive readiness" "${file_count} archives, last within 7d"
                fi
            fi
        fi
    fi
else
    step_skip "5" "Session archive readiness" "SessionEnd hook not configured"
fi

# ===================================================================
# Steps 6+
# ===================================================================

echo ""
echo "${BOLD}--- Extended checks ---${RESET}"
echo ""

# ---------------------------------------------------------------------------
# 6. Full script syntax validation
# ---------------------------------------------------------------------------
# Source scripts only: scripts/ and shared/hooks/. The aitools deploy/ is frozen
# and no longer read (incident #176); check-pre-push step 7 builds the generated
# scripts into a temporary dotprofile copy.
sh_errors=0
step6_sh_files=()
for f in "$REPO_ROOT"/scripts/*.sh; do
    [ -f "$f" ] && step6_sh_files+=("$f")
done
if [ -d "$REPO_ROOT/shared/hooks" ]; then
    while IFS= read -r f; do
        [ -f "$f" ] && step6_sh_files+=("$f")
    done < <(find "$REPO_ROOT/shared/hooks" -type f -name '*.sh' | LC_ALL=C sort)
fi
for f in "${step6_sh_files[@]}"; do
    [ -f "$f" ] || continue
    if ! bash -n "$f" 2>/dev/null; then
        echo "      FAIL: $f"
        sh_errors=$((sh_errors + 1))
    fi
done
if [ "$sh_errors" -eq 0 ]; then
    step_pass "6" "Full syntax (.sh)"
else
    step_fail "6" "Full syntax (.sh)" "$sh_errors file(s) failed"
fi

# PS1 validation
if require_pwsh "6" "Full syntax (.ps1)"; then
    ps1_errors=0
    for f in "$REPO_ROOT"/scripts/*.ps1; do
        [ -f "$f" ] || continue
        if ! pwsh -NoProfile -Command "
            \$e = \$null
            \$null = [System.Management.Automation.Language.Parser]::ParseFile('$f', [ref]\$null, [ref]\$e)
            if (\$e.Count -gt 0) { \$e | ForEach-Object { Write-Host \"  line \$(\$_.Extent.StartLineNumber): \$(\$_.Message)\" }; exit 1 }
        " 2>/dev/null; then
            echo "      FAIL: $(basename "$f")"
            ps1_errors=$((ps1_errors + 1))
        fi
    done
    if [ "$ps1_errors" -eq 0 ]; then
        step_pass "6" "Full syntax (.ps1)"
    else
        step_fail "6" "Full syntax (.ps1)" "$ps1_errors file(s) failed"
    fi
fi

# ---------------------------------------------------------------------------
# 7. deploy/ drift audit (retired)
# ---------------------------------------------------------------------------
# Retired (M5-Fixes item 3): the step ran build-deploy.sh with this shell's HOME,
# which replaces the real dotprofile deploy/ (incident #86 class), then diffed the
# frozen aitools deploy/, which build-deploy no longer writes, so it always passed.
# check-pre-push step 7 runs on every push (commander, 2026-10-26) and does the real
# check: a rebuild into a temporary copy of the dotprofile under a temporary HOME.
# This step never runs build-deploy.sh; the number stays so outputs stay stable.
step_skip "7" "deploy/ drift audit" "retired: check-pre-push step 7 rebuilds into a temp dotprofile copy"

# ---------------------------------------------------------------------------
# 9. Source-of-truth consistency
# ---------------------------------------------------------------------------
# Count registry tools that carry lifecycle.platformStatus (the registry JSON is
# the source of truth; reference/tool-registry.md is deprecated, T-Q7).
registry_json="$REPO_ROOT/registries/tool-registry.json"
lifecycle_fields=0
if [ -f "$registry_json" ] && command -v python3 >/dev/null 2>&1; then
    # A parse error prints nothing; the non-numeric guard below turns it into the WARN path.
    lifecycle_fields=$(python3 -c 'import json,sys; t=json.load(open(sys.argv[1]))["tools"]; print(sum(1 for v in t.values() if (v.get("lifecycle") or {}).get("platformStatus")))' "$registry_json" 2>/dev/null || echo 0)
    case "$lifecycle_fields" in ''|*[!0-9]*) lifecycle_fields=0 ;; esac
fi
if [ "$lifecycle_fields" -gt 0 ]; then
    step_pass "9" "Source-of-truth consistency" "$lifecycle_fields tools with lifecycle.platformStatus"
else
    step_warn "9" "Source-of-truth consistency" "could not read lifecycle fields from registries/tool-registry.json"
fi

# ---------------------------------------------------------------------------
# 10. Key files inventory
# ---------------------------------------------------------------------------
inventory_errors=0
# Check that key source-of-truth files exist
for pf in \
    "registries/tool-registry.json" \
    "reference/tool-evaluation-criteria.md" \
    "reference/tool-evaluation-playbook.md" \
    "CLAUDE.md" \
    "shared/claude-shared.md" \
    "ROADMAP.md" \
    "reference/tool-ops-claude-code.md" \
    "reference/user-repo.md"; do
    if [ ! -f "$REPO_ROOT/$pf" ]; then
        echo "      missing: $pf"
        inventory_errors=$((inventory_errors + 1))
    fi
done
if [ "$inventory_errors" -eq 0 ]; then
    step_pass "10" "Key files inventory"
else
    step_fail "10" "Key files inventory" "$inventory_errors file(s) missing"
fi

# ---------------------------------------------------------------------------
# 11. Cross-platform pairing
# ---------------------------------------------------------------------------
pairing_errors=0
for f in "$REPO_ROOT"/scripts/setup-*.sh; do
    [ -f "$f" ] || continue
    base=$(basename "$f" .sh)
    if [ ! -f "$REPO_ROOT/scripts/${base}.ps1" ]; then
        echo "      unpaired: scripts/${base}.sh (no .ps1)"
        pairing_errors=$((pairing_errors + 1))
    fi
done
for f in "$REPO_ROOT"/scripts/setup-*.ps1; do
    [ -f "$f" ] || continue
    base=$(basename "$f" .ps1)
    if [ ! -f "$REPO_ROOT/scripts/${base}.sh" ]; then
        echo "      unpaired: scripts/${base}.ps1 (no .sh)"
        pairing_errors=$((pairing_errors + 1))
    fi
done
if [ "$pairing_errors" -eq 0 ]; then
    step_pass "11" "Cross-platform pairing"
else
    step_fail "11" "Cross-platform pairing" "$pairing_errors unpaired script(s)"
fi

# ---------------------------------------------------------------------------
# 12. CLAUDE.md limits
# ---------------------------------------------------------------------------
claude_lines=$(wc -l < "$REPO_ROOT/CLAUDE.md" | tr -d ' ')
if [ "$claude_lines" -lt 200 ]; then
    step_pass "12" "CLAUDE.md limits" "$claude_lines lines (< 200)"
else
    step_fail "12" "CLAUDE.md limits" "$claude_lines lines (>= 200)"
fi

# ---------------------------------------------------------------------------
# 13. Reference link audit
# ---------------------------------------------------------------------------
ref_errors=0
while IFS= read -r ref; do
    # Extract path after @
    ref_path=$(echo "$ref" | sed 's/.*@//')
    if [ ! -f "$REPO_ROOT/$ref_path" ]; then
        echo "      broken @import: $ref_path"
        ref_errors=$((ref_errors + 1))
    fi
done < <(grep -oE '@reference/[A-Za-z0-9._/-]+' "$REPO_ROOT/CLAUDE.md" 2>/dev/null || true)
if [ "$ref_errors" -eq 0 ]; then
    step_pass "13" "Reference link audit"
else
    step_fail "13" "Reference link audit" "$ref_errors broken link(s)"
fi

# ---------------------------------------------------------------------------
# 14. Line ending audit
# ---------------------------------------------------------------------------
# Source scripts only: scripts/ and shared/hooks/ (the frozen aitools deploy/ is
# not read, incident #176).
crlf_count=0
step14_sh_files=()
for f in "$REPO_ROOT"/scripts/*.sh; do
    [ -f "$f" ] && step14_sh_files+=("$f")
done
if [ -d "$REPO_ROOT/shared/hooks" ]; then
    while IFS= read -r f; do
        [ -f "$f" ] && step14_sh_files+=("$f")
    done < <(find "$REPO_ROOT/shared/hooks" -type f -name '*.sh' | LC_ALL=C sort)
fi
for f in "${step14_sh_files[@]}"; do
    [ -f "$f" ] || continue
    if grep -rl $'\r' "$f" >/dev/null 2>&1; then
        echo "      CRLF: $f"
        crlf_count=$((crlf_count + 1))
    fi
done
if [ "$crlf_count" -eq 0 ]; then
    step_pass "14" "Line ending audit"
else
    step_fail "14" "Line ending audit" "$crlf_count file(s) with CRLF"
fi

# ---------------------------------------------------------------------------
# 15. MCP config deploy
# ---------------------------------------------------------------------------
step_skip "15" "MCP config deploy" "side-effect -- run setup scripts manually if needed"

# ---------------------------------------------------------------------------
# 16. Roadmap freshness
# ---------------------------------------------------------------------------
stale_count=0
if [ -f "$REPO_ROOT/ROADMAP.md" ]; then
    while IFS= read -r plan_file; do
        [ -n "$plan_file" ] || continue
        plan_path="$REPO_ROOT/$plan_file"
        if [ -f "$plan_path" ]; then
            # Check if modified in last 14 days
            mtime=$(get_mtime "$plan_path")
            now=$(date +%s)
            age_days=$(( (now - mtime) / 86400 ))
            if [ "$age_days" -gt 14 ]; then
                echo "      stale ($age_days days): $plan_file"
                stale_count=$((stale_count + 1))
            fi
        fi
    done < <(grep -oE 'plans/[^ |)]+' "$REPO_ROOT/ROADMAP.md" 2>/dev/null || true)
fi
if [ "$stale_count" -eq 0 ]; then
    step_pass "16" "Roadmap freshness"
else
    step_warn "16" "Roadmap freshness" "$stale_count plan(s) not updated in 14+ days"
fi

# ---------------------------------------------------------------------------
# 17. Hook verification
# ---------------------------------------------------------------------------
if [ -f "$settings_file" ] && grep -qE 'session-archive|dispatch\.py.*--event[[:space:]]+SessionEnd' "$settings_file" 2>/dev/null; then
    if [ -n "$USER_REPO_PATH" ] && [ -d "$USER_REPO_PATH" ]; then
        step_pass "17" "Hook verification"
    else
        step_warn "17" "Hook verification" "hook present but user repo dir missing"
    fi
else
    step_warn "17" "Hook verification" "SessionEnd hook not in settings.json"
fi

# ---------------------------------------------------------------------------
# 17b. Hook schema validation (deployed multi-harness hook configs)
# ---------------------------------------------------------------------------
# Reads ~/.aitools/hooks/.deployed-harnesses.json when present (falling back to
# ~/.claude/settings.json when absent) and validates every deployed harness's
# native hook config for valid JSON + harness-specific schema.
deployed_harnesses_file="$HOME/.aitools/hooks/.deployed-harnesses.json"
agy_config_dir="$(antigravity_config_dir)"
_pp17b_py=""
if command -v python3 >/dev/null 2>&1; then
    _pp17b_py="python3"
elif command -v python >/dev/null 2>&1; then
    _pp17b_py="python"
fi

if [ ! -f "$deployed_harnesses_file" ] && [ ! -f "$settings_file" ]; then
    step_skip "17b" "Hook schema validation" "no deployed hook configs found"
elif [ -n "$_pp17b_py" ]; then
    schema_rc=0
    schema_out=$("$_pp17b_py" -c '
import json, os, sys
from pathlib import Path

home = Path(sys.argv[1])
settings_file = Path(sys.argv[2])
deployed_file = Path(sys.argv[3])
agy_dir = Path(sys.argv[4])

errs = []
checked = []

harnesses = []
if deployed_file.is_file():
    try:
        marker = json.loads(deployed_file.read_text(encoding="utf-8"))
        if not isinstance(marker, dict) or not isinstance(marker.get("harnesses"), list):
            errs.append(".deployed-harnesses.json: expected object with harnesses[] list")
        else:
            harnesses = [h for h in marker["harnesses"] if isinstance(h, str) and h.strip()]
    except Exception as exc:
        errs.append(f".deployed-harnesses.json parse error: {exc}")
if not harnesses and settings_file.is_file():
    harnesses = ["claude-code"]

def validate_claude(path: Path) -> None:
    if not path.is_file():
        errs.append(f"claude-code: missing {path}")
        return
    try:
        s = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        errs.append(f"claude-code parse error: {exc}")
        return
    if not isinstance(s, dict):
        errs.append("claude-code: root must be JSON object")
        return
    hooks = s.get("hooks") or {}
    if not isinstance(hooks, dict):
        errs.append("claude-code: hooks must be an object")
        return
    for event, rules in hooks.items():
        if not isinstance(rules, list):
            errs.append(f"claude-code {event}: expected array")
            continue
        for rule in rules:
            if not isinstance(rule, dict):
                continue
            for h in (rule.get("hooks") or []):
                if not isinstance(h, dict):
                    continue
                if h.get("type") == "command" and not h.get("command"):
                    errs.append(f"claude-code {event}: type=command but no command field")
                if h.get("type") == "prompt" and not h.get("prompt"):
                    errs.append(f"claude-code {event}: type=prompt but no prompt field")
                if h.get("type") == "prompt" and h.get("command"):
                    errs.append(f"claude-code {event}: type=prompt has command field (should use prompt field)")
    checked.append("claude-code")

def validate_antigravity(path: Path) -> None:
    if not path.is_file():
        errs.append(f"antigravity: missing {path}")
        return
    try:
        s = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        errs.append(f"antigravity parse error: {exc}")
        return
    if not isinstance(s, dict):
        errs.append("antigravity: hooks.json root must be JSON object")
        return
    for group_name, group_val in s.items():
        if not isinstance(group_val, dict):
            errs.append(f"antigravity {group_name}: expected object")
            continue
        for ev, items in group_val.items():
            if ev == "enabled":
                continue
            if not isinstance(items, list):
                errs.append(f"antigravity {group_name}.{ev}: expected array")
                continue
            for item in items:
                if not isinstance(item, dict):
                    errs.append(f"antigravity {group_name}.{ev}: entry must be object")
                    continue
                if "hooks" in item:
                    if not isinstance(item["hooks"], list):
                        errs.append(f"antigravity {group_name}.{ev}: hooks must be array")
                        continue
                    for h in item["hooks"]:
                        if not isinstance(h, dict) or (h.get("type") == "command" and not h.get("command")):
                            errs.append(f"antigravity {group_name}.{ev}: command handler missing command")
                elif item.get("type") == "command" and not item.get("command"):
                    errs.append(f"antigravity {group_name}.{ev}: command handler missing command")
    checked.append("antigravity")

def validate_cursor(path: Path) -> None:
    if not path.is_file():
        errs.append(f"cursor: missing {path}")
        return
    try:
        s = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        errs.append(f"cursor parse error: {exc}")
        return
    if not isinstance(s, dict):
        errs.append("cursor: hooks.json root must be JSON object")
        return
    if "version" not in s or not isinstance(s.get("hooks"), dict):
        errs.append("cursor: hooks.json must contain version and hooks object")
        return
    for ev, handlers in s["hooks"].items():
        if not isinstance(handlers, list):
            errs.append(f"cursor {ev}: expected array")
            continue
        for h in handlers:
            if not isinstance(h, dict) or not h.get("command"):
                errs.append(f"cursor {ev}: handler missing command")
    checked.append("cursor")

path_map = {
    "grok-tui": home / ".grok" / "hooks" / "aitools.json",
    "codex": home / ".codex" / "hooks.json",
    "gemini-cli": home / ".gemini" / "settings.json",
}
for hid in harnesses:
    if hid == "claude-code":
        validate_claude(settings_file)
    elif hid == "antigravity":
        validate_antigravity(agy_dir / "hooks.json")
    elif hid == "cursor":
        validate_cursor(home / ".cursor" / "hooks.json")
    elif hid in path_map:
        p = path_map[hid]
        if p.is_file():
            try:
                d = json.loads(p.read_text(encoding="utf-8"))
                if not isinstance(d, dict):
                    errs.append(f"{hid}: root must be JSON object")
                else:
                    checked.append(hid)
            except Exception as exc:
                errs.append(f"{hid} parse error: {exc}")

if errs:
    print("; ".join(errs))
    sys.exit(1)
print(", ".join(checked) if checked else "valid")
' "$HOME" "$settings_file" "$deployed_harnesses_file" "$agy_config_dir" 2>&1) || schema_rc=$?
    if [ "$schema_rc" -ne 0 ]; then
        step_fail "17b" "Hook schema validation" "$schema_out"
    else
        step_pass "17b" "Hook schema validation" "$schema_out"
    fi
elif [ -f "$settings_file" ] && command -v node &>/dev/null; then
    schema_errors=$(node -e "
const fs = require('fs');
try {
    const s = JSON.parse(fs.readFileSync(process.argv[1], 'utf8'));
    const errs = [];
    for (const [event, rules] of Object.entries(s.hooks || {})) {
        for (const rule of (rules || [])) {
            for (const h of (rule.hooks || [])) {
                if (h.type === 'command' && !h.command)
                    errs.push(event + ': type=command but no command field');
                if (h.type === 'prompt' && !h.prompt)
                    errs.push(event + ': type=prompt but no prompt field');
                if (h.type === 'prompt' && h.command)
                    errs.push(event + ': type=prompt has command field (should use prompt field)');
            }
        }
    }
    if (errs.length) { console.log(errs.join('; ')); process.exit(1); }
} catch(e) { console.log('parse error: ' + e.message); process.exit(1); }
" "$settings_file" 2>/dev/null) || true
    if [ -n "$schema_errors" ]; then
        step_fail "17b" "Hook schema validation" "$schema_errors"
    else
        step_pass "17b" "Hook schema validation" "claude-code (node fallback)"
    fi
else
    step_skip "17b" "Hook schema validation" "python and node unavailable"
fi

# ---------------------------------------------------------------------------
# 18. Untracked file hygiene
# ---------------------------------------------------------------------------
untracked=$(git status --porcelain 2>/dev/null | grep '^??' | grep -E '\.(md|sh|ps1|mdc)$' || true)
if [ -z "$untracked" ]; then
    step_pass "18" "Untracked file hygiene"
else
    count=$(echo "$untracked" | wc -l | tr -d ' ')
    step_warn "18" "Untracked file hygiene" "$count untracked script/doc file(s)"
fi

# ---------------------------------------------------------------------------
# 19. Config merge audit
# ---------------------------------------------------------------------------
overwrite_count=0
for f in "$REPO_ROOT"/scripts/setup-*.sh "$REPO_ROOT"/scripts/setup-*.ps1; do
    [ -f "$f" ] || continue
    if grep -qE 'cat[[:space:]]*>' "$f" 2>/dev/null; then
        fname=$(basename "$f")
        # Skip if header says "sole owner" (check first 15 lines, matching PS1 TotalCount 15)
        if ! head -15 "$f" | grep -i 'sole owner' >/dev/null; then
            echo "      potential blind overwrite: $fname"
            overwrite_count=$((overwrite_count + 1))
        fi
    fi
done
if [ "$overwrite_count" -eq 0 ]; then
    step_pass "19" "Config merge audit"
else
    step_warn "19" "Config merge audit" "$overwrite_count script(s) with potential blind overwrite"
fi

# ---------------------------------------------------------------------------
# 20. CC version-dep review
# ---------------------------------------------------------------------------
cc_version=$(claude --version 2>/dev/null | sed -n '1p' || echo "unknown")
registry_version=$(grep -E 'Current version' "$REPO_ROOT/reference/tool-ops-claude-code.md" 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sed -n '1p' || echo "unknown")
if [ "$cc_version" = "unknown" ]; then
    step_skip "20" "CC version-dep review" "claude CLI not found"
elif echo "$cc_version" | grep "$registry_version" >/dev/null; then
    step_pass "20" "CC version-dep review" "v$registry_version"
else
    step_warn "20" "CC version-dep review" "CLI: $cc_version vs registry: $registry_version"
fi

# ---------------------------------------------------------------------------
# 21. Tool version freshness
# ---------------------------------------------------------------------------
# Versions come from registries/tool-registry.json tools.<key>.versions
# (tool-versions.json was deleted, S2L-Q6).
versions_json="$REPO_ROOT/registries/tool-registry.json"
if [ ! -f "$versions_json" ]; then
    step_skip "21" "Tool version freshness" "registries/tool-registry.json not found"
elif ! command -v python3 >/dev/null 2>&1; then
    step_skip "21" "Tool version freshness" "python3 not available"
else
    ver21_warns=0
    ver21_ok=0
    ver21_skip=0
    ver21_details=""
    # D1 fix: bash 3.2 does not support process substitution + heredoc in a
    # single construct (< <(cmd <<'HEREDOC')). Use a temp file for the Python
    # script instead. This is safe on all bash versions.
    _ver21_pyscript=$(mktemp)
    _ver21_output=$(mktemp)
    cat > "$_ver21_pyscript" <<'PYEOF'
import json, os, sys, subprocess, datetime, platform
with open(sys.argv[1]) as f:
    data = json.load(f)
today = datetime.date.today()
TOOL_CMDS = {
    'brew':             ['brew', '--version'],
    'vercel-cli':       ['vercel', '--version'],
    'antigravity-cli':  ['agy', '--version'],
    'codex':            ['codex', '--version'],
    'opencode':         ['opencode', '--version'],
    'grok-build':       ['agent', '--version'],
    'node':             ['node', '--version'],
    'pandoc':           ['pandoc', '--version'],
    'pwsh':             ['pwsh', '--version'],
    'rust-cargo':       ['cargo', '--version'],
    'typst':            ['typst', '--version'],
    'gh-cli':           ['gh', '--version'],
    'modal-cli':        ['modal', '--version'],
    'python':           ['python3', '--version'],
    'uv':               ['uv', '--version'],
    'go':               ['go', 'version'],
    'datadog-pup':      ['pup', 'version'],
    'perl':             ['perl', '--version'],
    'bash':             ['bash', '--version'],
    # Managed library (tool-lifecycle.md "Managed libraries"): version from package metadata
    'pywinpty':         ['python3', '-c', "import importlib.metadata as m; print(m.version('pywinpty'))"],
    # markdownlint-cli2 has no --version flag; --help prints the version banner on line 1 and exits 2 by design
    'markdownlint-cli2': ['markdownlint-cli2', '--help'],
}
if platform.system() == 'Darwin' and os.path.exists('/usr/libexec/PlistBuddy'):
    if os.path.exists('/Applications/Antigravity.app/Contents/Info.plist'):
        TOOL_CMDS['antigravity'] = ['/usr/libexec/PlistBuddy', '-c', 'Print :CFBundleShortVersionString', '/Applications/Antigravity.app/Contents/Info.plist']
    if os.path.exists('/Applications/Antigravity IDE.app/Contents/Info.plist'):
        TOOL_CMDS['antigravity-ide'] = ['/usr/libexec/PlistBuddy', '-c', 'Print :CFBundleShortVersionString', '/Applications/Antigravity IDE.app/Contents/Info.plist']
plat_key = {'Darwin': 'macos', 'Windows': 'windows'}.get(platform.system(), 'linux')
plat_name = {'macos': 'macOS', 'windows': 'Windows', 'linux': 'Linux'}[plat_key]
for key, tool in data['tools'].items():
    val = tool.get('versions') or {}
    if val.get('maintenanceFile'):
        continue  # covered by step 20
    else:
        plat_ver = (val.get(plat_key) or {}).get('lastVerifiedVersion')
        if not plat_ver:
            print(f"SKIP|{key}|no {plat_name} version in registry")
            continue
        cmd = TOOL_CMDS.get(key)
        if not cmd:
            print(f"SKIP|{key}|no version command defined")
            continue
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
            # Non-zero exit codes (e.g. markdownlint-cli2 --help exits 2 by design)
            # are accepted cleanly; search stdout + stderr lines for the version string.
            combined = "\n".join(p for p in ((r.stdout or "").strip(), (r.stderr or "").strip()) if p)
            all_lines = combined.split("\n") if combined else [""]
            # Search all output lines for version (handles tools that emit
            # warnings/deprecation notices before the version line)
            if any(plat_ver in line for line in all_lines):
                print(f"OK|{key}|")
            else:
                print(f"WARN|{key}|installed='{all_lines[0]}' manifest='{plat_ver}'")
        except FileNotFoundError:
            print(f"SKIP|{key}|not installed (manifest: {plat_ver})")
        except subprocess.TimeoutExpired:
            print(f"WARN|{key}|version check timed out (manifest: {plat_ver})")
# MCP servers (@latest / remote): mcpServers.<key>.versions.lastReviewed must be
# within 30 days (the check tool-versions.json carried before S2L-Q6).
for key, srv in (data.get('mcpServers') or {}).items():
    last_reviewed = (srv.get('versions') or {}).get('lastReviewed')
    if not last_reviewed:
        print(f"WARN|{key}|lastReviewed not set")
        continue
    days = (today - datetime.date.fromisoformat(last_reviewed)).days
    if days > 30:
        print(f"WARN|{key}|lastReviewed {last_reviewed} ({days}d ago, >30d)")
    else:
        print(f"OK|{key}|")
PYEOF
    python3 "$_ver21_pyscript" "$versions_json" > "$_ver21_output" 2>/dev/null || true
    while IFS='|' read -r v21_status v21_tool v21_msg; do
        case "$v21_status" in
            OK)   ver21_ok=$((ver21_ok + 1)) ;;
            SKIP) ver21_skip=$((ver21_skip + 1))
                  ver21_details="${ver21_details}      SKIP ${v21_tool}: ${v21_msg}\n" ;;
            WARN) ver21_warns=$((ver21_warns + 1))
                  ver21_details="${ver21_details}      WARN ${v21_tool}: ${v21_msg}\n" ;;
        esac
    done < "$_ver21_output"
    rm -f "$_ver21_pyscript" "$_ver21_output"
    [ -n "$ver21_details" ] && printf "%b" "$ver21_details"
    if [ "$ver21_warns" -eq 0 ]; then
        step_pass "21" "Tool version freshness" "${ver21_ok} OK, ${ver21_skip} skipped"
    else
        step_warn "21" "Tool version freshness" "$ver21_warns tool(s) out of date; ${ver21_ok} OK, ${ver21_skip} skipped"
    fi
fi

# ---------------------------------------------------------------------------
# Step 22: Logging hygiene audit
# ---------------------------------------------------------------------------
step22_fail=0

# 22a: Winget output filtering -- check that no setup-*.ps1 has unfiltered
#      winget Split/ForEach logging (single-line ForEach without a filter guard)
bad_winget_files=""
for ps1 in "$REPO_ROOT"/scripts/setup-*.ps1; do
    [ -f "$ps1" ] || continue
    # Bad pattern: single-line ForEach piping wingetOutput Split to Log without filter
    if perl -0777 -ne 'exit 0 if /\$wingetOutput\.Trim\(\)\.Split\([^)]+\)\s*\|\s*ForEach-Object\s*\{\s*Log\s+\$_\.TrimEnd\(\)\s*\}/; exit 1' "$ps1"; then
        bad_winget_files="$bad_winget_files $(basename "$ps1")"
    fi
done
if [ -n "$bad_winget_files" ]; then
    step_fail "22a" "Winget output filtering" "unfiltered logging in:$bad_winget_files"
    step22_fail=1
else
    step_pass "22a" "Winget output filtering" "all setup-*.ps1 filter winget progress chars"
fi

# 22b: Cloud MCP in setup-user-mcp -- verify both source scripts define
#      show_cloud_mcp_status / Show-CloudMcpStatus and call it in exit section
step22b_fail=0
# Bash: check exit section calls show_cloud_mcp_status
mcp_exit_bash=$(sed -n '/BEGIN exit/,/END exit/p' "$REPO_ROOT/scripts/setup-user-mcp.sh")
if ! echo "$mcp_exit_bash" | grep 'show_cloud_mcp_status' >/dev/null; then
    step22b_fail=1
    echo "      FAIL: scripts/setup-user-mcp.sh missing show_cloud_mcp_status in exit section"
fi
# PS1: check exit section calls Show-CloudMcpStatus
mcp_exit_ps1=$(sed -n '/BEGIN exit/,/END exit/p' "$REPO_ROOT/scripts/setup-user-mcp.ps1")
if ! echo "$mcp_exit_ps1" | grep 'Show-CloudMcpStatus' >/dev/null; then
    step22b_fail=1
    echo "      FAIL: scripts/setup-user-mcp.ps1 missing Show-CloudMcpStatus in exit section"
fi
if [ "$step22b_fail" -eq 0 ]; then
    step_pass "22b" "Cloud MCP in setup-user-mcp" "both source scripts call show_cloud_mcp_status in exit"
else
    step_fail "22b" "Cloud MCP in setup-user-mcp" "missing from one or both source scripts"
    step22_fail=1
fi

# ---------------------------------------------------------------------------
# 23. Script standards compliance (extensive only)
# ---------------------------------------------------------------------------
if $EXTENSIVE; then
    if [ -f "$REPO_ROOT/scripts/check-script-compliance.sh" ]; then
        echo ""
        echo "${BOLD}--- Step 23: Script standards compliance ---${RESET}"
        if bash "$REPO_ROOT/scripts/check-script-compliance.sh"; then
            step_pass "23" "Script standards compliance" "all checks passed"
        else
            step_fail "23" "Script standards compliance" "one or more checks failed"
        fi
    else
        step_skip "23" "Script standards compliance" "check-script-compliance.sh not found"
    fi
fi

# ---------------------------------------------------------------------------
# 24. Summary panel DETAIL support (extensive only)
# ---------------------------------------------------------------------------
if $EXTENSIVE; then
    step24_ok=true
    # Verify show_summary in aitools-lib.sh handles DETAIL category
    if ! grep -q 'DETAIL' scripts/aitools-lib.sh 2>/dev/null; then
        step24_ok=false
    fi
    # Verify Show-Summary in aitools-lib.ps1 handles DETAIL category
    if ! grep -q 'DETAIL' scripts/aitools-lib.ps1 2>/dev/null; then
        step24_ok=false
    fi
    # Verify write_summary accepts DETAIL (check for documentation or usage)
    detail_usage=$(grep -r 'write_summary DETAIL\|Write-Summary.*DETAIL' scripts/ 2>/dev/null | grep -v '^\s*#' || true)
    if [ -z "$detail_usage" ]; then
        step24_ok=false
    fi

    if $step24_ok; then
        step_pass "24" "Summary panel DETAIL support" "DETAIL category in lib + scripts"
    else
        step_fail "24" "Summary panel DETAIL support" "DETAIL not fully implemented"
    fi
fi

# ---------------------------------------------------------------------------
# 25. CLI tools table sync
# ---------------------------------------------------------------------------
# Extract direct invocation commands from registries/tool-registry.json:
# tools.<key>.lifecycle.invocation.command when it is a single command word
# (reference/tool-registry.md is deprecated, T-Q7).
registry_cmds=""
if command -v python3 >/dev/null 2>&1; then
    # A parse error yields an empty list, which takes the SKIP branch below.
    registry_cmds=$(python3 -c 'import json,re,sys; t=json.load(open(sys.argv[1]))["tools"]; [print(c) for c in sorted({((v.get("lifecycle") or {}).get("invocation") or {}).get("command") or "" for v in t.values()}) if re.fullmatch(r"[A-Za-z0-9._-]+", c)]' \
        "$REPO_ROOT/registries/tool-registry.json" 2>/dev/null || true)
fi
# Fallback: if no matches, skip
if [ -z "$registry_cmds" ]; then
    step_skip "25" "CLI tools table sync" "could not parse registry invocations"
else
    # Extract commands from shared/claude-shared.md table
    # Lines like: | Go | `go` |
    shared_cmds=$(perl -ne 'print "$1\n" if /^\|[^|]+\|\s*`([^`]+)`/' \
        "$REPO_ROOT/shared/claude-shared.md" \
        | perl -pe 's/ \(.*?\)//' | sort -u)
    missing=""
    while IFS= read -r cmd; do
        [ -z "$cmd" ] && continue
        if ! echo "$shared_cmds" | grep -xF "$cmd" >/dev/null; then
            missing="$missing $cmd"
        fi
    done <<< "$registry_cmds"
    if [ -z "$missing" ]; then
        step_pass "25" "CLI tools table sync" "shared/claude-shared.md matches registry"
    else
        step_warn "25" "CLI tools table sync" "missing from Managed CLI Tools:$missing"
    fi
fi

# ---------------------------------------------------------------------------
# 26. Deploy scripts list sync
# ---------------------------------------------------------------------------
# Extract unique script basenames from build-deploy.sh blog lines
# Lines like: blog "Copying deploy/setup-go.sh" or blog "Generating deploy/setup-user-claude.ps1"
build_script="$REPO_ROOT/scripts/build-deploy.sh"
if [ ! -f "$build_script" ]; then
    step_skip "26" "Deploy scripts list sync" "build-deploy.sh not found"
else
    # Get unique base script names (without .sh/.ps1 extension)
    deploy_bases=$(perl -ne 'print "$1\n" if m{blog "(?:Copying|Generating) deploy/(\S+)"}' \
        "$build_script" | perl -pe 's/\.sh$//; s/\.ps1$//' | sort -u)
    # Read CLAUDE.md deploy line
    # grep may not match; || true prevents set -e abort
    claude_deploy=$(grep 'build-deploy.sh.*generates' "$REPO_ROOT/CLAUDE.md" || true)
    if [ -z "$claude_deploy" ]; then
        step_skip "26" "Deploy scripts list sync" "could not find deploy reference in CLAUDE.md"
    else
        missing_deploy=""
        while IFS= read -r base; do
            [ -z "$base" ] && continue
            # Check if the base name appears in CLAUDE.md (full name or abbreviated -suffix)
            if ! echo "$claude_deploy" | grep -F "$base" >/dev/null; then
                short=$(echo "$base" | perl -pe 's/^setup-user-//; s/^setup-//')
                if ! echo "$claude_deploy" | grep -F -- "-$short" >/dev/null; then
                    if ! echo "$claude_deploy" | grep -F "$short" >/dev/null; then
                        missing_deploy="$missing_deploy $base"
                    fi
                fi
            fi
        done <<< "$deploy_bases"
        if [ -z "$missing_deploy" ]; then
            step_pass "26" "Deploy scripts list sync" "CLAUDE.md lists all deploy scripts"
        else
            step_warn "26" "Deploy scripts list sync" "missing from CLAUDE.md:$missing_deploy"
        fi
    fi
fi

# ---------------------------------------------------------------------------
# 27. Build prerequisites installed
# ---------------------------------------------------------------------------
if command -v cargo >/dev/null 2>&1; then
    # check_build_prereqs outputs NAME|INSTALL per line, returns 1 if any missing
    prereq_output=$(check_build_prereqs "cargo") || true
    if [ -n "$prereq_output" ]; then
        while IFS='|' read -r pname pinstall; do
            [ -z "$pname" ] && continue
            echo "      Missing: $pname -- $pinstall"
        done <<< "$prereq_output"
        # '-' operand: BSD paste (macOS) requires an explicit file; without it
        # paste prints usage, exits 1, and set -e aborts the whole checklist.
        prereq_names=$(echo "$prereq_output" | cut -d'|' -f1 | paste -sd ', ' -)
        step_warn "27" "Build prerequisites installed" "missing: $prereq_names"
    else
        step_pass "27" "Build prerequisites installed"
    fi
else
    step_skip "27" "Build prerequisites installed" "cargo not installed"
fi

# ---------------------------------------------------------------------------
# 28. Deploy state integrity (retired)
# ---------------------------------------------------------------------------
# The managed-file model has no deploy state (SOURCE is the source of truth);
# ~/.aitools/deploy-state/ from older versions is left on disk and unused.
step_skip "28" "Deploy state integrity" "retired: managed files keep no deploy state"

# ---------------------------------------------------------------------------
# 29. Deployment menu parity audit
# ---------------------------------------------------------------------------
if $EXTENSIVE; then
    ps1_lib="$REPO_ROOT/scripts/aitools-lib.ps1"
    sh_lib="$REPO_ROOT/scripts/aitools-lib.sh"
    # The menu letters printed by printf / [Console]::Write lines and the
    # prompts passed to read_menu_choice / Read-MenuChoice, compared in
    # scripts/check-menu-parity.pl (same script as the PS1 step 29; its header
    # lists the blind spots). Exit 0 match, 1 mismatch, 2 usage or read error;
    # the last output line is the summary. Capture the exit without a set -e abort.
    if ! command -v perl >/dev/null 2>&1; then
        # Command-existence check with an explicit fallback (the SKIP)
        step_skip "29" "Deployment menu parity audit" "perl not available"
    else
        mp_rc=0
        mp_out=$(perl "$REPO_ROOT/scripts/check-menu-parity.pl" "$sh_lib" "$ps1_lib" 2>&1) || mp_rc=$?
        mp_last=$(printf '%s\n' "$mp_out" | tail -n 1)
        if [ "$mp_rc" -eq 0 ]; then
            step_pass "29" "Deployment menu parity audit" "PS1 and bash menus match: $mp_last"
        else
            printf '%s\n' "$mp_out" | perl -pe 's/^/      /'
            step_fail "29" "Deployment menu parity audit" "$mp_last (exit $mp_rc)"
        fi
    fi
fi

# ---------------------------------------------------------------------------
# 30. Return value coverage audit
# ---------------------------------------------------------------------------
if $EXTENSIVE; then
    sh_lib="$REPO_ROOT/scripts/aitools-lib.sh"
    ps1_lib="$REPO_ROOT/scripts/aitools-lib.ps1"
    # Extract all MANAGED_FILE_RESULT values from bash lib
    sh_returns=$(perl -ne 'print "$1\n" if /MANAGED_FILE_RESULT="(\w[\w-]*)"/' "$sh_lib" | sort -u | paste -s -d , -)
    # Extract Deploy-ManagedFile return values from PS1 lib
    ps1_returns=$(perl -ne 'print "$1\n" if /return\s+"([\w-]+)"/ && !/return ""/' "$ps1_lib" | sort -u | paste -s -d , -)
    # Check deploy_tracker_record cases in bash
    sh_tracker=$(perl -ne 'print "$1\n" if /^\s+([\w-]+)\)\s/' "$sh_lib" | sort -u | paste -s -d , -)
    # Check Record-DeployOutcome cases in PS1
    ps1_tracker=$(perl -ne 'print "$1\n" if /^\s+"([\w-]+)"\s+\{/' "$ps1_lib" | sort -u | paste -s -d , -)
    missing=""
    # Audit the inline-handling caller (setup-user-claude). setup-user-mcp no longer
    # calls deploy_managed_file (skills moved to setup-user-skills); skills/hooks delegate
    # handling to deploy_tracker_record, covered by the tracker/state-machine audits (31).
    for caller in "$REPO_ROOT/scripts/setup-user-claude.sh"; do
        cname=$(basename "$caller")
        for val in $(echo "$sh_returns" | tr ',' ' '); do
            if ! grep -q "$val" "$caller"; then
                missing="${missing}${missing:+; }$cname missing $val"
            fi
        done
    done
    if [ -z "$missing" ]; then
        step_pass "30" "Return value coverage audit" "all callers handle: $sh_returns"
    else
        step_fail "30" "Return value coverage audit" "$missing"
    fi
fi

# ---------------------------------------------------------------------------
# 31. Deployment state machine sync
# ---------------------------------------------------------------------------
if $EXTENSIVE; then
    sh_lib="$REPO_ROOT/scripts/aitools-lib.sh"
    ps1_lib="$REPO_ROOT/scripts/aitools-lib.ps1"
    # Compare MANAGED_FILE_RESULT sets (scoped to target functions via flip-flop)
    sh_results=$(perl -ne 'if (/^deploy_managed_file\b/ .. (/^\w+.*\(\)\s*\{/ && !/deploy_managed_file/)) { print "$1\n" if /MANAGED_FILE_RESULT="(\w[\w-]*)"/ }' "$sh_lib" | sort -u | paste -s -d , -)
    ps1_results=$(perl -ne 'if (/^function Deploy-ManagedFile\b/ .. (/^function / && !/Deploy-ManagedFile/)) { print "$1\n" if /return\s+"([\w-]+)"/ }' "$ps1_lib" | sort -u | paste -s -d , -)
    # Compare tracker case sets (scoped to target functions via flip-flop)
    sh_tracker=$(perl -ne 'if (/^deploy_tracker_record\b/ .. (/^\w+.*\(\)\s*\{/ && !/deploy_tracker_record/)) { if (/^\s+([\w|.-]+)\)\s/) { for (split /\|/, $1) { print "$_\n" } } }' "$sh_lib" | sort -u | paste -s -d , -)
    ps1_tracker=$(perl -ne 'if (/^function Record-DeployOutcome\b/ .. (/^function / && !/Record-DeployOutcome/)) { while (/-eq\s+"([\w-]+)"|"([\w-]+)"\s*\{/g) { print(($1 // $2) . "\n") } }' "$ps1_lib" | sort -u | paste -s -d , -)
    issues=""
    if [ "$sh_results" != "$ps1_results" ]; then
        issues="return values: bash=$sh_results ps1=$ps1_results"
    fi
    if [ "$sh_tracker" != "$ps1_tracker" ]; then
        issues="${issues}${issues:+; }tracker cases: bash=$sh_tracker ps1=$ps1_tracker"
    fi
    if [ -z "$issues" ]; then
        step_pass "31" "Deployment state machine sync" "PS1 and bash return values match"
    else
        step_fail "31" "Deployment state machine sync" "$issues"
    fi
fi

# ---------------------------------------------------------------------------
# 32. Hook-registration parity audit
# ---------------------------------------------------------------------------
# Single-source check: every hook in shared/hooks/hooks-manifest.json must be
# registered in BOTH setup-user-hooks.sh (node block: mergeHookEntry) and
# setup-user-hooks.ps1 (MergeHookEntry). Closes the bash<->PS1 drift that let
# scratch-init/harvest go unregistered on Windows (RCA, plan §5). Also audits
# build-deploy.sh: manifest-driven preflight/embed, no literal hook filenames
# outside comments (issue #9). The comparison runs in python
# (scripts/check-hook-parity.py) -- same script as the PS1 step 32.
if $EXTENSIVE; then
    manifest="$REPO_ROOT/shared/hooks/hooks-manifest.json"
    sh_setup="$REPO_ROOT/scripts/setup-user-hooks.sh"
    ps1_setup="$REPO_ROOT/scripts/setup-user-hooks.ps1"
    bd_script="$REPO_ROOT/scripts/build-deploy.sh"
    if [ ! -f "$manifest" ] || [ ! -f "$sh_setup" ] || [ ! -f "$ps1_setup" ] || [ ! -f "$bd_script" ]; then
        step_skip "32" "Hook-registration parity audit" "manifest, setup script, or build-deploy missing"
    elif ! command -v python3 >/dev/null 2>&1 && ! command -v python >/dev/null 2>&1; then
        step_skip "32" "Hook-registration parity audit" "python not available"
    else
        py=python3
        command -v python3 >/dev/null 2>&1 || py=python
        # Parity comparison done entirely in python (scripts/check-hook-parity.py) --
        # set-based, no platform sort-order fragility. Capture exit without set -e abort.
        parity_out=$("$py" "$REPO_ROOT/scripts/check-hook-parity.py" "$manifest" "$sh_setup" "$ps1_setup" "$bd_script" 2>&1) && parity_rc=0 || parity_rc=$?
        if [ "$parity_rc" -eq 0 ]; then
            step_pass "32" "Hook-registration parity audit" "$parity_out"
        else
            step_fail "32" "Hook-registration parity audit" "$parity_out"
        fi
    fi
fi

# ---------------------------------------------------------------------------
# Summary + exit
# ---------------------------------------------------------------------------
print_summary

if [ "$FAIL_COUNT" -gt 0 ]; then
    exit 1
else
    exit 0
fi
