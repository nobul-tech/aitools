#!/usr/bin/env bash
# test-setup-user-mcp-antigravity.sh -- isolated-HOME tests for unified MCP
# configuration in scripts/aitools-lib.sh and scripts/setup-user-mcp.sh, plus
# offline sync-vendored-skills.sh checks.
#
# Covers:
#   - Fresh Antigravity mcp_config.json creation (chrome-devtools-mcp --isolated,
#     vercel & webflow with serverUrl + disabled: true)
#   - Idempotent re-run (verified, 0 new backups)
#   - Healing missing --isolated while preserving unmanaged servers & top-level keys
#   - Legacy "chrome-devtools" key migration & deduplication into "chrome-devtools-mcp"
#   - Preserving user-added extra flags & merging profile.json mcp.chromeDevtoolsArgs
#   - Preserving user "disabled": false toggle & "url" alias equivalence (plus stale URL heal)
#   - 3-state Antigravity enabled-plugin collision guard (explicit true, explicit false,
#     omitted enabled key default-true, omitted enabled + plugin.json disabled: true)
#     and verifying config.json is NEVER modified
#   - Corrupt JSON & non-object JSON refusal without --force, recovery with --force
#   - --dry-run preview without writes
#   - Claude-absent / Antigravity-present and Claude-present / Antigravity-absent
#     independence, plus neither-installed error
#   - D-CHR2 claude-code-web args (on Linux)
#   - Offline sync-vendored-skills.sh sync, stale-file pruning, companion preservation, --check
#
# Platform targeting (plans/ci-platform-targeting.md): macOS/Linux only.
# Windows runs tests/mcp/test-setup-user-mcp-antigravity.ps1 natively with pwsh.
#
# Usage: bash tests/mcp/test-setup-user-mcp-antigravity.sh [--bash-only] [--help]
#   AITOOLS_TEST_BASH=/bin/bash runs scripts under macOS Bash 3.2.

set -uo pipefail

# OS guard: macOS/Linux only.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/mcp/test-setup-user-mcp-antigravity.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/mcp/test-setup-user-mcp-antigravity.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

for arg in "$@"; do
    case "$arg" in
        --help|-h) perl -ne 'print if $. >= 2 && $. <= 27' "$0"; exit 0 ;;
        --bash-only) ;;
        *) printf 'Unknown option: %s (see --help)\n' "$arg"; exit 1 ;;
    esac
done

TB="${AITOOLS_TEST_BASH:-bash}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MCP_SCRIPT="$ROOT/scripts/setup-user-mcp.sh"
SYNC_SCRIPT="$ROOT/scripts/sync-vendored-skills.sh"
LIB_SCRIPT="$ROOT/scripts/aitools-lib.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# Build a clean PATH that includes node, perl, and standard POSIX tools,
# but EXCLUDES ~/.local/bin (so real `agy` or `claude` on a dev machine never leaks in).
NODE_BIN="$(command -v node)"
NODE_DIR="$(dirname "$NODE_BIN")"
PERL_BIN="$(command -v perl)"
PERL_DIR="$(dirname "$PERL_BIN")"
CLEAN_BASE_PATH="${NODE_DIR}:${PERL_DIR}:/usr/bin:/bin"

PASS=0
FAIL=0

check() {
    local name="$1"
    local expr="$2"
    if eval "$expr"; then
        printf 'PASS %s\n' "$name"
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$name"
        FAIL=$((FAIL + 1))
        if [ -n "${C:-}" ] && [ -f "$C/out" ]; then
            perl -pe 's/^/      | /' "$C/out"
        fi
        if [ -n "${C:-}" ] && [ -f "$C/summary" ]; then
            perl -pe 's/^/   SUM| /' "$C/summary"
        fi
    fi
}

setup_case() {
    C="$TMP_ROOT/$1"
    mkdir -p "$C/home" "$C/logs" "$C/bin"
    : > "$C/summary"
}

run_mcp() {
    local extra_path="$1"
    shift
    local p="$CLEAN_BASE_PATH"
    if [ -n "$extra_path" ]; then
        p="${extra_path}:${p}"
    fi
    : > "$C/summary"
    env -i \
        HOME="$C/home" \
        PATH="$p" \
        TMPDIR="${TMPDIR:-/tmp}" \
        AITOOLS_LOG_DIR="$C/logs" \
        AITOOLS_SUMMARY_FILE="$C/summary" \
        AITOOLS_PROFILE_FILE="${CASE_PROFILE_FILE:-}" \
        AITOOLS_ENVIRONMENT="${CASE_ENV:-local}" \
        "$TB" "$MCP_SCRIPT" "$@" > "$C/out" 2>&1
    CASE_RC=$?
}

write_claude_stub() {
    local dir="$1"
    cat > "$dir/claude" <<'STUB'
#!/usr/bin/env bash
state_dir="${HOME}/.claude-stub"
mkdir -p "$state_dir"
if [ "${1:-}" = "mcp" ] && [ "${2:-}" = "list" ]; then
    if [ -f "$state_dir/list.txt" ]; then
        cat "$state_dir/list.txt"
    fi
    exit 0
fi
if [ "${1:-}" = "mcp" ] && [ "${2:-}" = "remove" ]; then
    exit 0
fi
if [ "${1:-}" = "mcp" ] && [ "${2:-}" = "add" ]; then
    printf '%s\n' "$*" >> "$state_dir/add.log"
    exit 0
fi
exit 0
STUB
    chmod +x "$dir/claude"
}

json_check() {
    local file="$1"
    local expr="$2"
    node -e "
const fs = require('fs');
const data = JSON.parse(fs.readFileSync(process.argv[1], 'utf8'));
const ok = (function(d) { return Boolean($expr); })(data);
process.exit(ok ? 0 : 1);
" "$file"
}

baks_count() {
    local dir="$1"
    local n=0 f=""
    for f in "$dir"/mcp_config.json.bak.*; do
        [ -f "$f" ] && n=$((n + 1))
    done
    printf '%d' "$n"
}

# ---------------------------------------------------------------------------
# Case 1: Fresh create (Antigravity only, claude CLI absent)
# ---------------------------------------------------------------------------
setup_case fresh-agy-only
mkdir -p "$C/home/.gemini/config"
CASE_PROFILE_FILE=""
CASE_ENV="local"
run_mcp ""
check "fresh-agy-only: exit 0 without claude CLI" "[ $CASE_RC -eq 0 ]"
check "fresh-agy-only: claude mcp reported n/a" "grep -F 'OK|claude mcp|n/a (not installed)' '$C/summary' >/dev/null"
check "fresh-agy-only: antigravity mcp reported created" "grep -F 'OK|antigravity mcp|created' '$C/summary' >/dev/null"
check "fresh-agy-only: chrome-devtools-mcp has -y and --isolated" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"chrome-devtools-mcp\"].command === \"npx\" && JSON.stringify(d.mcpServers[\"chrome-devtools-mcp\"].args) === JSON.stringify([\"-y\",\"chrome-devtools-mcp@latest\",\"--isolated\"])'"
check "fresh-agy-only: vercel has serverUrl and disabled true" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers.vercel.serverUrl === \"https://mcp.vercel.com\" && d.mcpServers.vercel.disabled === true'"
check "fresh-agy-only: webflow has serverUrl and disabled true" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers.webflow.serverUrl === \"https://mcp.webflow.com/mcp\" && d.mcpServers.webflow.disabled === true'"
check "fresh-agy-only: zero backups on fresh create" "[ \"\$(baks_count '$C/home/.gemini/config')\" = '0' ]"

# ---------------------------------------------------------------------------
# Case 2: Idempotent re-run on Case 1 output
# ---------------------------------------------------------------------------
cp "$C/home/.gemini/config/mcp_config.json" "$C/before.json"
run_mcp ""
check "idempotent: exit 0" "[ $CASE_RC -eq 0 ]"
check "idempotent: antigravity mcp reported verified" "grep -F 'OK|antigravity mcp|verified' '$C/summary' >/dev/null"
check "idempotent: file byte-identical" "cmp -s '$C/before.json' '$C/home/.gemini/config/mcp_config.json'"
check "idempotent: still zero backups" "[ \"\$(baks_count '$C/home/.gemini/config')\" = '0' ]"

# ---------------------------------------------------------------------------
# Case 3: Heal missing --isolated + preserve unmanaged server & top-level key
# ---------------------------------------------------------------------------
setup_case heal-isolated
mkdir -p "$C/home/.gemini/config"
cat > "$C/home/.gemini/config/mcp_config.json" <<'JSON'
{
  "customTopLevel": { "keep": true },
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "npx",
      "args": ["-y", "chrome-devtools-mcp@latest"]
    },
    "my-custom-server": {
      "command": "python3",
      "args": ["server.py"]
    }
  }
}
JSON
cp "$C/home/.gemini/config/mcp_config.json" "$C/orig.json"
run_mcp ""
check "heal-isolated: exit 0" "[ $CASE_RC -eq 0 ]"
check "heal-isolated: antigravity mcp updated" "grep -F 'OK|antigravity mcp|updated' '$C/summary' >/dev/null"
check "heal-isolated: --isolated added" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"chrome-devtools-mcp\"].args.includes(\"--isolated\")'"
check "heal-isolated: unmanaged server preserved" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"my-custom-server\"].command === \"python3\"'"
check "heal-isolated: unmanaged top-level key preserved" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.customTopLevel && d.customTopLevel.keep === true'"
check "heal-isolated: 1 backup created matching original" "[ \"\$(baks_count '$C/home/.gemini/config')\" = '1' ] && cmp -s '$C/orig.json' '$C/home/.gemini/config/'mcp_config.json.bak.*"

# ---------------------------------------------------------------------------
# Case 4: Legacy "chrome-devtools" key migration & deduplication
# ---------------------------------------------------------------------------
setup_case dedupe-legacy
mkdir -p "$C/home/.gemini/config"
cat > "$C/home/.gemini/config/mcp_config.json" <<'JSON'
{
  "mcpServers": {
    "chrome-devtools": {
      "command": "npx",
      "args": ["-y", "chrome-devtools-mcp@1.14.0", "--categoryExtensions"],
      "env": { "LEGACY_VAR": "1" }
    },
    "chrome-devtools-mcp": {
      "command": "npx",
      "args": ["-y", "chrome-devtools-mcp@latest", "--memoryDebugging"],
      "timeoutSeconds": 240
    }
  }
}
JSON
run_mcp ""
check "dedupe-legacy: exit 0" "[ $CASE_RC -eq 0 ]"
check "dedupe-legacy: legacy chrome-devtools key deleted" "json_check '$C/home/.gemini/config/mcp_config.json' '!(\"chrome-devtools\" in d.mcpServers)'"
check "dedupe-legacy: chrome-devtools-mcp has canonical + both extra flags" "json_check '$C/home/.gemini/config/mcp_config.json' 'JSON.stringify(d.mcpServers[\"chrome-devtools-mcp\"].args) === JSON.stringify([\"-y\",\"chrome-devtools-mcp@latest\",\"--isolated\",\"--memoryDebugging\",\"--categoryExtensions\"])'"
check "dedupe-legacy: inherited env and preserved timeoutSeconds" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"chrome-devtools-mcp\"].env.LEGACY_VAR === \"1\" && d.mcpServers[\"chrome-devtools-mcp\"].timeoutSeconds === 240'"

# ---------------------------------------------------------------------------
# Case 5: profile.json mcp.chromeDevtoolsArgs merge + idempotency
# ---------------------------------------------------------------------------
setup_case profile-extra-args
mkdir -p "$C/home/.gemini/config"
cat > "$C/profile.json" <<'JSON'
{
  "version": 2,
  "mcp": {
    "chromeDevtoolsArgs": ["--backgroundNewPages", "--categoryExtensions"]
  }
}
JSON
cat > "$C/home/.gemini/config/mcp_config.json" <<'JSON'
{
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "npx",
      "args": ["-y", "chrome-devtools-mcp@latest", "--categoryExtensions", "--memoryDebugging"]
    }
  }
}
JSON
CASE_PROFILE_FILE="$C/profile.json"
run_mcp ""
check "profile-extra-args: exit 0" "[ $CASE_RC -eq 0 ]"
check "profile-extra-args: merged without duplicate --categoryExtensions" "json_check '$C/home/.gemini/config/mcp_config.json' 'JSON.stringify(d.mcpServers[\"chrome-devtools-mcp\"].args) === JSON.stringify([\"-y\",\"chrome-devtools-mcp@latest\",\"--isolated\",\"--backgroundNewPages\",\"--categoryExtensions\",\"--memoryDebugging\"])'"
run_mcp ""
check "profile-extra-args: second run verified (idempotent)" "grep -F 'OK|antigravity mcp|verified' '$C/summary' >/dev/null"
CASE_PROFILE_FILE=""

# ---------------------------------------------------------------------------
# Case 6: Preserve user disabled: false, url alias equivalence, stale URL heal
# ---------------------------------------------------------------------------
setup_case preserve-disabled
mkdir -p "$C/home/.gemini/config"
cat > "$C/home/.gemini/config/mcp_config.json" <<'JSON'
{
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "npx",
      "args": ["-y", "chrome-devtools-mcp@latest", "--isolated"]
    },
    "vercel": {
      "serverUrl": "https://mcp.vercel.com",
      "disabled": false,
      "timeoutSeconds": 120
    },
    "webflow": {
      "url": "https://mcp.webflow.com/mcp",
      "disabled": false
    }
  }
}
JSON
cp "$C/home/.gemini/config/mcp_config.json" "$C/orig.json"
run_mcp ""
check "preserve-disabled: exit 0" "[ $CASE_RC -eq 0 ]"
check "preserve-disabled: url alias treated as equivalent -> verified" "grep -F 'OK|antigravity mcp|verified' '$C/summary' >/dev/null"
check "preserve-disabled: file untouched" "cmp -s '$C/orig.json' '$C/home/.gemini/config/mcp_config.json'"

# Now plant stale /sse URL on webflow while keeping disabled: false
cat > "$C/home/.gemini/config/mcp_config.json" <<'JSON'
{
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "npx",
      "args": ["-y", "chrome-devtools-mcp@latest", "--isolated"]
    },
    "vercel": {
      "serverUrl": "https://mcp.vercel.com",
      "disabled": false
    },
    "webflow": {
      "url": "https://mcp.webflow.com/sse",
      "disabled": false
    }
  }
}
JSON
run_mcp ""
check "stale-url-heal: exit 0" "[ $CASE_RC -eq 0 ]"
check "stale-url-heal: webflow healed to serverUrl and old url removed" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers.webflow.serverUrl === \"https://mcp.webflow.com/mcp\" && !(\"url\" in d.mcpServers.webflow)'"
check "stale-url-heal: webflow disabled: false preserved" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers.webflow.disabled === false'"

# ---------------------------------------------------------------------------
# Case 7: 3-state Antigravity enabled-plugin collision guard (read-only config.json)
# ---------------------------------------------------------------------------
setup_case plugin-guard
mkdir -p \
    "$C/home/.gemini/config/plugins/vercel-plugin" \
    "$C/home/.gemini/config/plugins/webflow-omitted/.antigravity-plugin" \
    "$C/home/.gemini/config/plugins/disabled-explicit" \
    "$C/home/.gemini/config/plugins/disabled-manifest"

# config.json:
#   vercel-plugin: enabled=true (explicit)
#   webflow-omitted: enabled key OMITTED (must default to enabled!)
#   disabled-explicit: enabled=false (must be skipped -> we DO manage chrome-devtools-mcp)
#   disabled-manifest: absent from config.json, plugin.json has disabled: true (must be skipped)
cat > "$C/home/.gemini/config/config.json" <<'JSON'
{
  "plugins": {
    "vercel-plugin": {
      "enabled": true
    },
    "webflow-omitted": {
      "installedFrom": { "id": "webflow/webflow-skills" }
    },
    "disabled-explicit": {
      "enabled": false
    }
  }
}
JSON
cp "$C/home/.gemini/config/config.json" "$C/config-orig.json"

cat > "$C/home/.gemini/config/plugins/vercel-plugin/mcp_config.json" <<'JSON'
{ "mcpServers": { "vercel": { "serverUrl": "https://mcp.vercel.com" } } }
JSON
cat > "$C/home/.gemini/config/plugins/webflow-omitted/.antigravity-plugin/plugin.json" <<'JSON'
{ "name": "webflow-skills", "version": "1.0.10" }
JSON
cat > "$C/home/.gemini/config/plugins/webflow-omitted/mcp_config.json" <<'JSON'
{ "mcpServers": { "webflow": { "serverUrl": "https://mcp.webflow.com/mcp" } } }
JSON
cat > "$C/home/.gemini/config/plugins/disabled-explicit/mcp_config.json" <<'JSON'
{ "mcpServers": { "chrome-devtools-mcp": { "command": "npx", "args": ["foo"] } } }
JSON
cat > "$C/home/.gemini/config/plugins/disabled-manifest/plugin.json" <<'JSON'
{ "name": "disabled-manifest", "disabled": true }
JSON
cat > "$C/home/.gemini/config/plugins/disabled-manifest/mcp_config.json" <<'JSON'
{ "mcpServers": { "chrome-devtools-mcp": { "command": "npx", "args": ["bar"] } } }
JSON

run_mcp ""
check "plugin-guard: exit 0" "[ $CASE_RC -eq 0 ]"
check "plugin-guard: vercel skipped (explicit enabled=true)" "json_check '$C/home/.gemini/config/mcp_config.json' '!(\"vercel\" in d.mcpServers)'"
check "plugin-guard: webflow skipped (omitted enabled defaults to true)" "json_check '$C/home/.gemini/config/mcp_config.json' '!(\"webflow\" in d.mcpServers)'"
check "plugin-guard: chrome-devtools-mcp managed (disabled plugins ignored)" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"chrome-devtools-mcp\"].args.includes(\"--isolated\")'"
check "plugin-guard: DETAIL logged for vercel plugin ownership" "grep -F 'DETAIL|antigravity mcp|vercel: owned by plugin vercel-plugin' '$C/summary' >/dev/null"
check "plugin-guard: DETAIL logged for webflow plugin ownership" "grep -F 'DETAIL|antigravity mcp|webflow: owned by plugin webflow-omitted' '$C/summary' >/dev/null"
check "plugin-guard: config.json never modified" "cmp -s '$C/config-orig.json' '$C/home/.gemini/config/config.json'"

# ---------------------------------------------------------------------------
# Case 8: Corrupt JSON refusal & --force recovery
# ---------------------------------------------------------------------------
setup_case corrupt-json
mkdir -p "$C/home/.gemini/config"
printf '{ not valid json\n' > "$C/home/.gemini/config/mcp_config.json"
cp "$C/home/.gemini/config/mcp_config.json" "$C/corrupt-orig"

run_mcp ""
check "corrupt-refuse: exits non-zero without --force" "[ $CASE_RC -ne 0 ]"
check "corrupt-refuse: records config corrupt error" "grep -F 'ERROR|antigravity mcp|config corrupt|' '$C/summary' >/dev/null"
check "corrupt-refuse: corrupt file untouched" "cmp -s '$C/corrupt-orig' '$C/home/.gemini/config/mcp_config.json'"
check "corrupt-refuse: zero backups created" "[ \"\$(baks_count '$C/home/.gemini/config')\" = '0' ]"

# Non-object JSON array, scalar string, and {"mcpServers": null} also refused
printf '[1, 2, 3]\n' > "$C/home/.gemini/config/mcp_config.json"
run_mcp ""
check "corrupt-array: exits non-zero without --force" "[ $CASE_RC -ne 0 ]"

printf '"hello"\n' > "$C/home/.gemini/config/mcp_config.json"
run_mcp ""
check "corrupt-scalar: exits non-zero without --force" "[ $CASE_RC -ne 0 ] && grep -F 'ERROR|antigravity mcp|config corrupt|' '$C/summary' >/dev/null"

printf '{"mcpServers": null}\n' > "$C/home/.gemini/config/mcp_config.json"
run_mcp ""
check "corrupt-null-servers: exits non-zero without --force" "[ $CASE_RC -ne 0 ] && grep -F 'ERROR|antigravity mcp|config corrupt|' '$C/summary' >/dev/null"

# --force recovers corrupt file with backup + warning
printf '{ not valid json\n' > "$C/home/.gemini/config/mcp_config.json"
run_mcp "" --force
check "corrupt-force: exits 0" "[ $CASE_RC -eq 0 ]"
check "corrupt-force: warns about corrupt overwrite" "grep -F 'WARN|antigravity mcp|overwrote corrupt' '$C/summary' >/dev/null"
check "corrupt-force: 1 backup saved" "[ \"\$(baks_count '$C/home/.gemini/config')\" = '1' ]"
check "corrupt-force: valid JSON written" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"chrome-devtools-mcp\"].args.includes(\"--isolated\")'"

# Non-array chromeDevtoolsArgs scalar warns and falls back cleanly (isolated case so backup count does not collide with corrupt-force)
setup_case bad-profile-scalar
mkdir -p "$C/home/.gemini/config"
printf '{"version":2,"mcp":{"chromeDevtoolsArgs":123}}\n' > "$C/bad-profile.json"
printf '{}\n' > "$C/home/.gemini/config/mcp_config.json"
CASE_PROFILE_FILE="$C/bad-profile.json"
run_mcp ""
check "bad-profile-scalar: warns and succeeds with default args" "[ $CASE_RC -eq 0 ] && grep -F 'must be an array of strings -- ignored' '$C/out' >/dev/null"
CASE_PROFILE_FILE=""

# ---------------------------------------------------------------------------
# Case 9: --dry-run writes nothing
# ---------------------------------------------------------------------------
setup_case dry-run
mkdir -p "$C/home/.gemini/config"
run_mcp "" --dry-run
check "dry-run-fresh: exits 0" "[ $CASE_RC -eq 0 ]"
check "dry-run-fresh: mcp_config.json not created" "[ ! -e '$C/home/.gemini/config/mcp_config.json' ]"

printf '{ broken\n' > "$C/home/.gemini/config/mcp_config.json"
run_mcp "" --dry-run
check "dry-run-corrupt: exits 0 with warning" "[ $CASE_RC -eq 0 ] && grep -F 'WARN|antigravity mcp|[DRY RUN] mcp_config.json is corrupt' '$C/summary' >/dev/null"

# ---------------------------------------------------------------------------
# Case 10: Harness independence (Claude-only and Neither-installed)
# ---------------------------------------------------------------------------
setup_case claude-only
write_claude_stub "$C/bin"
cat > "$C/profile.json" <<'JSON'
{
  "version": 2,
  "mcp": {
    "chromeDevtoolsArgs": ["--categoryExtensions"]
  }
}
JSON
CASE_PROFILE_FILE="$C/profile.json"
run_mcp "$C/bin"
check "claude-only: exits 0" "[ $CASE_RC -eq 0 ]"
check "claude-only: claude mcp configured" "grep -F 'OK|claude mcp|configured' '$C/summary' >/dev/null"
check "claude-only: profile.json mcp.chromeDevtoolsArgs passed to claude mcp add" "grep -F -- '--categoryExtensions' '$C/home/.claude-stub/add.log' >/dev/null"
check "claude-only: antigravity mcp n/a" "grep -F 'OK|antigravity mcp|n/a (not installed)' '$C/summary' >/dev/null"
check "claude-only: ~/.gemini/config not spuriously created" "[ ! -e '$C/home/.gemini/config' ]"
CASE_PROFILE_FILE=""

setup_case neither-installed
run_mcp ""
check "neither-installed: exits 1" "[ $CASE_RC -eq 1 ]"
check "neither-installed: records error" "grep -F 'ERROR|claude mcp|MCP servers not registered|' '$C/summary' >/dev/null"

# ---------------------------------------------------------------------------
# Case 11: D-CHR2 claude-code-web args (Linux only)
# ---------------------------------------------------------------------------
if [ "$(uname -s)" = "Linux" ]; then
    setup_case web-dchr2
    mkdir -p "$C/home/.gemini/config"
    CASE_ENV="claude-code-web"
    run_mcp ""
    check "web-dchr2: exits 0" "[ $CASE_RC -eq 0 ]"
    check "web-dchr2: includes --headless and --chromeArg=--no-sandbox" "json_check '$C/home/.gemini/config/mcp_config.json' 'd.mcpServers[\"chrome-devtools-mcp\"].args.includes(\"--headless\") && d.mcpServers[\"chrome-devtools-mcp\"].args.includes(\"--chromeArg=--no-sandbox\")'"
    CASE_ENV="local"
fi

# ---------------------------------------------------------------------------
# Case 12: Offline sync-vendored-skills.sh check (sync, prune, preserve, --check)
# ---------------------------------------------------------------------------
setup_case sync-offline
mkdir -p "$C/upstream/skills/a11y-debugging/references" \
    "$C/upstream/skills/chrome-devtools" \
    "$C/target/a11y-debugging" \
    "$C/target/chrome-devtools-aitools" \
    "$C/target/unrelated-skill"

printf '# a11y v1.16.0\n' > "$C/upstream/skills/a11y-debugging/SKILL.md"
printf '# snippets\n' > "$C/upstream/skills/a11y-debugging/references/a11y-snippets.md"
printf '# chrome-devtools v1.16.0\n' > "$C/upstream/skills/chrome-devtools/SKILL.md"
printf 'stale\n' > "$C/target/a11y-debugging/stale.md"
printf '# companion\n' > "$C/target/chrome-devtools-aitools/SKILL.md"
printf '# unrelated\n' > "$C/target/unrelated-skill/SKILL.md"

cat > "$C/manifest.json" <<'JSON'
{
  "schemaVersion": "1.0",
  "sources": [
    {
      "id": "chrome-devtools-mcp",
      "repo": "ChromeDevTools/chrome-devtools-mcp",
      "tag": "chrome-devtools-mcp-v1.16.0",
      "version": "1.16.0",
      "skillsPath": "skills",
      "skills": ["a11y-debugging", "chrome-devtools"]
    }
  ]
}
JSON

env HOME="$C/home" AITOOLS_LOG_DIR="$C/logs" "$TB" "$SYNC_SCRIPT" \
    --manifest "$C/manifest.json" --source-dir "$C/upstream" --target-dir "$C/target" > "$C/out" 2>&1
SYNC_RC=$?
check "sync-offline: sync exits 0" "[ $SYNC_RC -eq 0 ]"
check "sync-offline: references subdir synced" "[ -f '$C/target/a11y-debugging/references/a11y-snippets.md' ]"
check "sync-offline: stale file pruned" "[ ! -e '$C/target/a11y-debugging/stale.md' ]"
check "sync-offline: companion skill preserved" "[ -f '$C/target/chrome-devtools-aitools/SKILL.md' ]"
check "sync-offline: unrelated skill preserved" "[ -f '$C/target/unrelated-skill/SKILL.md' ]"

env HOME="$C/home" AITOOLS_LOG_DIR="$C/logs" "$TB" "$SYNC_SCRIPT" --check \
    --manifest "$C/manifest.json" --source-dir "$C/upstream" --target-dir "$C/target" > "$C/out" 2>&1
CHK_RC=$?
check "sync-offline: --check exits 0 when clean" "[ $CHK_RC -eq 0 ]"

printf 'drifted\n' >> "$C/target/chrome-devtools/SKILL.md"
env HOME="$C/home" AITOOLS_LOG_DIR="$C/logs" "$TB" "$SYNC_SCRIPT" --check \
    --manifest "$C/manifest.json" --source-dir "$C/upstream" --target-dir "$C/target" > "$C/out" 2>&1
DRIFT_RC=$?
check "sync-offline: --check exits 1 on drift" "[ $DRIFT_RC -eq 1 ]"

printf '\n=== test-setup-user-mcp-antigravity.sh: %d PASS, %d FAIL ===\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
