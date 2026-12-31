#!/usr/bin/env bash
# test-setup-user-codex.sh -- isolated-HOME tests for scripts/setup-user-codex.sh
# and codex_config_dir / codex_is_installed library helpers.
#
# Intent:
#   Purpose: Verify scripts/setup-user-codex.sh presence guarding, inlined
#     ~/.codex/AGENTS.md assembly with .aitools-rules-manifest retirement and
#     65,536-byte cap enforcement + rollback, AGENTS.override.md warning,
#     ~/.codex/config.toml merge via toml_config_merge (preserving [hooks.state]
#     and user settings), strict prohibition on creating ~/.codex/skills/ or
#     ~/.codex/rules/, dry-run, help, idempotent reruns, and library helpers.
#   Scope: Isolated POSIX unit tests for scripts/setup-user-codex.sh and
#     codex_config_dir / codex_is_installed in scripts/aitools-lib.sh (zero
#     real-HOME mutations, sanitized PATH). Windows tests live in
#     tests/codex/test-setup-user-codex.ps1.
#   Audience: Contributors, CI (macOS Bash 5 + 3.2, Linux), and reviewers
#     verifying OpenAI Codex user-scope fan-out.
#
# Platform: macOS and Linux (POSIX-guarded; Windows twin is
# tests/codex/test-setup-user-codex.ps1). Bash 3.2 compatible.
# Usage: bash tests/codex/test-setup-user-codex.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only), so neither a uname shim nor OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/codex/test-setup-user-codex.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/codex/test-setup-user-codex.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'next if $. == 1; last unless /^#/; s/^# ?//; print' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/setup-user-codex.sh"
LIB="$ROOT/scripts/aitools-lib.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
case "$TB" in
    /*) ;;
    *) TB="$(command -v "$TB")" ;;
esac

TMP_ROOT="$(mktemp -d)"
cleanup() { chmod -R u+rwx "$TMP_ROOT" 2>/dev/null || true; cd / && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
SUITE_START=$(date +%s)

case "$(uname -s)" in
    Darwin) PLATFORM="macos" ;;
    *)      PLATFORM="linux" ;;
esac

# Build a sanitized POSIX system-tools dir so host binaries (especially codex)
# never leak into isolated presence-guard tests.
SYSBIN="$TMP_ROOT/sysbin"
mkdir -p "$SYSBIN"
for util in bash sh env uname date dirname basename mkdir rm cat tr grep sed perl readlink stat chmod mktemp cp mv ln wc cut tee tail sort find hostname od ls diff cmp; do
    util_path=$(command -v "$util" 2>/dev/null || true)
    if [ -n "$util_path" ] && [ -x "$util_path" ]; then
        ln -sf "$util_path" "$SYSBIN/$util"
    fi
done

PASS=0
FAIL=0
C=""
H=""
CASE_RC=0

check() { # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"
        FAIL=$((FAIL + 1))
        if [ -n "$C" ]; then
            if [ -f "$C/summary" ]; then
                printf '      | -- summary\n'
                perl -pe 's/\r//g; s/^/      | /' "$C/summary"
            fi
            if [ -f "$C/logs/deploy.log" ]; then
                printf '      | -- deploy.log (tail)\n'
                tail -n 20 "$C/logs/deploy.log" | perl -pe 's/^/      | /'
            fi
            if [ -f "$C/out" ]; then
                printf '      | -- out (tail)\n'
                perl -pe 's/\e\[[0-9;]*m//g; s/\r//g; s/^/      | /' "$C/out" | tail -n 20
            fi
        fi
    fi
}

setup_case() { # name
    C="$TMP_ROOT/$1"
    H="$C/home"
    mkdir -p "$H" "$C/logs" "$C/bin"
    : > "$C/summary"
}

stage_user_and_rules() { # home_dir
    local h="$1"
    mkdir -p "$h/.aitools/instructions" "$h/.aitools/rules" "$h/.aitools/skills/delegate"
    cat > "$h/.aitools/instructions/USER.md" <<'EOF'
# Shared AI Harness Preferences

Prefer simple, minimal solutions.
EOF
    printf -- '---\npaths:\n  - "**/*"\n---\n## Delegation\n\nFollow delegation rule.\n' > "$h/.aitools/rules/delegation.md"
    printf '## Prompt Turn\n\nFollow prompt-turn checklist.\n' > "$h/.aitools/rules/prompt-turn.md"
    printf '## Scratch\n\nUse session scratch.\n' > "$h/.aitools/rules/scratch.md"
    printf '## Subagent First\n\nDelegate first.\n' > "$h/.aitools/rules/subagent-first.md"
    printf '## Tool Ops\n\nCheck tool ops.\n' > "$h/.aitools/rules/tool-ops.md"
    printf '## Web Sources\n\nRead web in real browser.\n' > "$h/.aitools/rules/web-sources.md"
    printf '## Retired Rule\n\nShould never appear in AGENTS.md.\n' > "$h/.aitools/rules/retired-rule.md"
    printf 'Backup copy should be ignored.\n' > "$h/.aitools/rules/delegation.md.bak.2026-01-01T000000Z"
    printf 'Non-markdown file should be ignored.\n' > "$h/.aitools/rules/notes.txt"
    printf '# aitools rules manifest v1\ndelegation.md\tshared\nprompt-turn.md\tshared\nretired-rule.md\tretired\nscratch.md\tshared\nsubagent-first.md\tshared\ntool-ops.md\tshared\nweb-sources.md\tshared\n' \
        > "$h/.aitools/rules/.aitools-rules-manifest"
    printf '# delegate skill\n' > "$h/.aitools/skills/delegate/SKILL.md"
}

make_codex_bin() { # dest_path
    mkdir -p "$(dirname "$1")"
    cat > "$1" <<'EOF'
#!/usr/bin/env bash
printf 'codex-cli 0.180.0\n'
EOF
    chmod +x "$1"
}

run_script() { # extra_env_pairs... -- script_args...
    : > "$C/summary"
    local env_args=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do
        env_args+=("$1")
        shift
    done
    if [ "${1:-}" = "--" ]; then shift; fi
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_USER_REPO_PATH \
        -u AITOOLS_PROFILE_FILE -u AITOOLS_PROFILE_SH -u CODEX_HOME \
        -u AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES \
        HOME="$H" PATH="$C/bin:$SYSBIN" \
        AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
        ${env_args[@]+"${env_args[@]}"} \
        "$TB" "$SCRIPT" "$@" < /dev/null > "$C/out" 2>&1
    CASE_RC=$?
}

file_bytes() { # path
    perl -e 'my $s = -s $ARGV[0]; print defined($s) ? $s : -1' -- "$1"
}

# =========================================================================
# 0. Library helpers: codex_config_dir & codex_is_installed
# =========================================================================
setup_case lib-helpers

LIB_DEFAULT=$(env -u CODEX_HOME HOME="$H" PATH="$SYSBIN" \
    "$TB" -c 'source "$1"; codex_config_dir' _ "$LIB" 2>"$C/out")
check "lib: codex_config_dir defaults to \$HOME/.codex" \
    "[ '$LIB_DEFAULT' = '$H/.codex' ]"

LIB_OVERRIDE=$(env CODEX_HOME="$C/custom-codex/" HOME="$H" PATH="$SYSBIN" \
    "$TB" -c 'source "$1"; codex_config_dir' _ "$LIB" 2>"$C/out")
check "lib: codex_config_dir honors CODEX_HOME and trims trailing slash" \
    "[ '$LIB_OVERRIDE' = '$C/custom-codex' ]"

env -u CODEX_HOME HOME="$H" PATH="$SYSBIN" \
    "$TB" -c 'source "$1"; codex_is_installed' _ "$LIB" >"$C/out" 2>&1
LIB_RC=$?
check "lib: codex_is_installed returns 1 when neither dir nor binary exists" \
    "[ '$LIB_RC' = 1 ]"

mkdir -p "$H/.codex"
env -u CODEX_HOME HOME="$H" PATH="$SYSBIN" \
    "$TB" -c 'source "$1"; codex_is_installed' _ "$LIB" >"$C/out" 2>&1
LIB_RC=$?
check "lib: codex_is_installed returns 0 when ~/.codex exists" \
    "[ '$LIB_RC' = 0 ]"
rmdir "$H/.codex"

make_codex_bin "$H/.local/bin/codex"
env -u CODEX_HOME HOME="$H" PATH="$SYSBIN" \
    "$TB" -c 'source "$1"; codex_is_installed' _ "$LIB" >"$C/out" 2>&1
LIB_RC=$?
check "lib: codex_is_installed returns 0 when ~/.local/bin/codex exists" \
    "[ '$LIB_RC' = 0 ]"

# =========================================================================
# 1. --help, -h, and bad argument
# =========================================================================
setup_case help-and-args
run_script -- --help
check "help --help: exit 0, prints Usage, ~/.codex NOT created, no summary rows" \
    "[ '$CASE_RC' = 0 ] && grep -F 'Usage: setup-user-codex.sh' '$C/out' >/dev/null && [ ! -e '$H/.codex' ] && [ ! -s '$C/summary' ]"

run_script -- -h
check "help -h: exit 0, prints Usage" \
    "[ '$CASE_RC' = 0 ] && grep -F 'Usage: setup-user-codex.sh' '$C/out' >/dev/null"

run_script -- --bogus-flag
check "bad arg: exit 1, ERROR row under codex, ~/.codex NOT created" \
    "[ '$CASE_RC' = 1 ] && grep -qxF 'ERROR|codex|bad arguments|unknown option: --bogus-flag (see --help)' '$C/summary' && [ ! -e '$H/.codex' ]"

# =========================================================================
# 2. Presence guard: absent, dir present, CODEX_HOME, PATH binary, standalone binary
# =========================================================================
setup_case absent
stage_user_and_rules "$H"
run_script --
check "absent: exit 0, OK|codex|n/a (not installed), ~/.codex NOT created" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex|n/a (not installed)' '$C/summary' && [ ! -e '$H/.codex' ]"

setup_case present-via-path-bin
stage_user_and_rules "$H"
make_codex_bin "$C/bin/codex"
run_script --
check "present via PATH binary: creates ~/.codex and deploys AGENTS.md + config.toml" \
    "[ '$CASE_RC' = 0 ] && [ -d '$H/.codex' ] && [ -f '$H/.codex/AGENTS.md' ] && [ -f '$H/.codex/config.toml' ] && grep -qxF 'OK|codex agents|1 added' '$C/summary' && grep -qxF 'OK|codex config|created' '$C/summary'"

setup_case present-via-standalone-bin
stage_user_and_rules "$H"
make_codex_bin "$H/.local/bin/codex"
run_script --
check "present via ~/.local/bin/codex: creates ~/.codex and deploys AGENTS.md + config.toml" \
    "[ '$CASE_RC' = 0 ] && [ -d '$H/.codex' ] && [ -f '$H/.codex/AGENTS.md' ] && [ -f '$H/.codex/config.toml' ]"

setup_case present-via-codex-home
stage_user_and_rules "$H"
mkdir -p "$C/custom-codex"
run_script "CODEX_HOME=$C/custom-codex" --
check "present via CODEX_HOME: deploys into CODEX_HOME and does NOT create ~/.codex" \
    "[ '$CASE_RC' = 0 ] && [ -f '$C/custom-codex/AGENTS.md' ] && [ -f '$C/custom-codex/config.toml' ] && [ ! -e '$H/.codex' ]"

setup_case config-dir-blocked-by-file
stage_user_and_rules "$H"
make_codex_bin "$C/bin/codex"
printf 'not a dir\n' > "$H/.codex"
run_script --
check "blocked config dir (regular file): exit 1, ERROR|codex|cannot create config dir" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|codex\|cannot create config dir\|' '$C/summary' >/dev/null"

# =========================================================================
# 3. Full AGENTS.md assembly, manifest retirement, frontmatter strip, order, idempotency
# =========================================================================
setup_case full-deploy
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
run_script --

check "full deploy: exit 0, OK codex agents + OK codex config, zero WARN/ERROR" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex agents|1 added' '$C/summary' && grep -qxF 'OK|codex config|created' '$C/summary' && ! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null"

check "AGENTS.md: includes USER.md and all 6 active rules in sorted order" "perl -e '
    local \$/; open my \$f, \"<:raw\", \$ARGV[0] or exit 1; my \$t = <\$f>; close \$f;
    exit 1 if length(\$t) == 0 || length(\$t) > 65536;
    my @need = (
        \"Prefer simple, minimal solutions.\",
        \"<!-- rule: delegation.md -->\",
        \"Follow delegation rule.\",
        \"<!-- rule: prompt-turn.md -->\",
        \"Follow prompt-turn checklist.\",
        \"<!-- rule: scratch.md -->\",
        \"Use session scratch.\",
        \"<!-- rule: subagent-first.md -->\",
        \"Delegate first.\",
        \"<!-- rule: tool-ops.md -->\",
        \"Check tool ops.\",
        \"<!-- rule: web-sources.md -->\",
        \"Read web in real browser.\",
    );
    my \$pos = -1;
    for my \$s (@need) {
        my \$i = index(\$t, \$s);
        exit 1 if \$i < 0 || \$i <= \$pos;
        \$pos = \$i;
    }
    exit 0;
' '$H/.codex/AGENTS.md'"

check "AGENTS.md: excludes retired rule, backup files, non-.md files, and stripped YAML frontmatter" "perl -e '
    local \$/; open my \$f, \"<:raw\", \$ARGV[0] or exit 1; my \$t = <\$f>; close \$f;
    for my \$bad (
        \"Should never appear in AGENTS.md.\",
        \"retired-rule.md\",
        \"Backup copy should be ignored.\",
        \"Non-markdown file should be ignored.\",
        \"paths:\",
    ) {
        exit 1 if index(\$t, \$bad) >= 0;
    }
    exit 0;
' '$H/.codex/AGENTS.md'"

check "config.toml (no dotprofile): sets project_doc_max_bytes = 65536 and [features] multi_agent = true" "perl -e '
    local \$/; open my \$f, \"<:raw\", \$ARGV[0] or exit 1; my \$t = <\$f>; close \$f;
    exit((\$t =~ /^project_doc_max_bytes\s*=\s*65536\s*\$/m && \$t =~ /^\[features\]\s*\$/m && \$t =~ /^multi_agent\s*=\s*true\s*\$/m) ? 0 : 1);
' '$H/.codex/config.toml'"

# Review Focus #2: NEVER create ~/.codex/skills/ or ~/.codex/rules/
check "Review Focus #2: NEVER creates ~/.codex/skills/ or ~/.codex/rules/" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.codex/skills' ] && [ ! -e '$H/.codex/rules' ]"

# Idempotent rerun
cp "$H/.codex/AGENTS.md" "$C/agents.snap"
cp "$H/.codex/config.toml" "$C/config.snap"
run_script --
check "idempotent rerun: exit 0, OK verified for both, zero WARN/ERROR, files byte-identical" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex agents|1 verified' '$C/summary' && grep -qxF 'OK|codex config|verified' '$C/summary' && ! grep -E '^(WARN|ERROR)\|' '$C/summary' >/dev/null && cmp -s '$C/agents.snap' '$H/.codex/AGENTS.md' && cmp -s '$C/config.snap' '$H/.codex/config.toml'"

# =========================================================================
# 4. Review Focus #2: existing ~/.codex/skills/.system/ and ~/.codex/rules/*.rules preserved
# =========================================================================
setup_case review-focus-2-preserve
stage_user_and_rules "$H"
mkdir -p "$H/.codex/skills/.system" "$H/.codex/rules"
printf 'openai-system-skill\n' > "$H/.codex/skills/.system/builtin.md"
printf 'prefix_rule(pattern=["git"], decision="allow")\n' > "$H/.codex/rules/user.rules"
run_script --
check "Review Focus #2 preserve: ~/.codex/skills/.system untouched and no harness skills added" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.codex/skills/.system/builtin.md' ] && grep -qxF 'openai-system-skill' '$H/.codex/skills/.system/builtin.md' && [ ! -e '$H/.codex/skills/delegate' ]"
check "Review Focus #2 preserve: ~/.codex/rules/user.rules untouched and zero .md written there" \
    "[ '$CASE_RC' = 0 ] && [ -f '$H/.codex/rules/user.rules' ] && grep -qF 'prefix_rule' '$H/.codex/rules/user.rules' && [ -z \"\$(find '$H/.codex/rules' -name '*.md')\" ]"

# =========================================================================
# 5. Missing staged instructions & rules
# =========================================================================
setup_case no-staged-instructions
mkdir -p "$H/.codex"
run_script --
check "no staged instructions/rules: AGENTS.md skipped n/a, config.toml still created" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex agents|n/a (no staged instructions)' '$C/summary' && [ ! -e '$H/.codex/AGENTS.md' ] && grep -qxF 'OK|codex config|created' '$C/summary' && [ -f '$H/.codex/config.toml' ]"

# =========================================================================
# 6. AGENTS.md byte cap: exact 65,536 B PASS, 65,537 B pre-write REJECT, post-write ROLLBACK
# =========================================================================
setup_case byte-cap-exact
mkdir -p "$H/.codex" "$H/.aitools/instructions"
# Header is: "<!-- aitools-generated: setup-user-codex (managed file -- edit ~/.aitools sources, not this file) -->\n\n" (105 bytes) + body + "\n" (1 byte) = 65536
perl -e '
    my $hdr = "<!-- aitools-generated: setup-user-codex (managed file -- edit ~/.aitools sources, not this file) -->\n\n";
    my $need = 65536 - length($hdr) - 1;
    open my $fh, ">:raw", $ARGV[0] or die $!;
    print $fh ("A" x $need) . "\n";
    close $fh;
' "$H/.aitools/instructions/USER.md"
run_script --
EXACT_SZ=$(file_bytes "$H/.codex/AGENTS.md")
check "byte cap exact 65,536 B: exit 0, AGENTS.md created at exact 65536 bytes" \
    "[ '$CASE_RC' = 0 ] && [ '$EXACT_SZ' = 65536 ] && grep -qxF 'OK|codex agents|1 added' '$C/summary'"

setup_case byte-cap-overflow
mkdir -p "$H/.codex" "$H/.aitools/instructions"
printf 'existing safe agents\n' > "$H/.codex/AGENTS.md"
perl -e '
    my $hdr = "<!-- aitools-generated: setup-user-codex (managed file -- edit ~/.aitools sources, not this file) -->\n\n";
    my $need = 65537 - length($hdr) - 1;
    open my $fh, ">:raw", $ARGV[0] or die $!;
    print $fh ("B" x $need) . "\n";
    close $fh;
' "$H/.aitools/instructions/USER.md"
run_script --
check "byte cap overflow 65,537 B: exit 1, ERROR validation failed, existing AGENTS.md untouched" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|codex agents\|validation failed: AGENTS\.md\|.*65536' '$C/summary' >/dev/null && grep -qxF 'existing safe agents' '$H/.codex/AGENTS.md'"

setup_case byte-cap-postwrite-rollback-update
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
printf 'original prior agents\n' > "$H/.codex/AGENTS.md"
run_script "AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES=10" --
check "post-write rollback (update): exit 1, ERROR recorded, prior AGENTS.md restored" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|codex agents\|validation failed: AGENTS\.md\|' '$C/summary' >/dev/null && grep -qxF 'original prior agents' '$H/.codex/AGENTS.md'"

setup_case byte-cap-postwrite-rollback-create
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
run_script "AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES=10" --
check "post-write rollback (create): exit 1, ERROR recorded, newly created AGENTS.md removed" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|codex agents\|validation failed: AGENTS\.md\|' '$C/summary' >/dev/null && [ ! -e '$H/.codex/AGENTS.md' ]"

# =========================================================================
# 7. AGENTS.override.md warning (non-blocking)
# =========================================================================
setup_case agents-override-warn
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
printf '# Local override\n' > "$H/.codex/AGENTS.override.md"
run_script --
check "AGENTS.override.md: exit 0, WARN recorded, override untouched, AGENTS.md still deployed" \
    "[ '$CASE_RC' = 0 ] && grep -E '^WARN\|codex agents\|.*AGENTS\.override\.md' '$C/summary' >/dev/null && grep -qxF '# Local override' '$H/.codex/AGENTS.override.md' && [ -f '$H/.codex/AGENTS.md' ]"

# =========================================================================
# 8. config.toml merge: preserve [hooks.state] & user keys/comments, profile override, corrupt file
# =========================================================================
setup_case config-preserve-and-backup
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
cat > "$H/.codex/config.toml" <<'EOF'
# Personal Codex configuration
model = "gpt-5.4"

[hooks.state]
last_session = "2026-12-30T00:00:00Z"
mode = "observe"

[mcp_servers.custom]
command = "echo"
EOF
run_script --
check "config merge preserve: exit 0, updated, backup created, preserves [hooks.state], user keys & comments" "
    [ '$CASE_RC' = 0 ] &&
    grep -qxF 'OK|codex config|updated' '$C/summary' &&
    [ -n \"\$(find '$H/.codex' -maxdepth 1 -name 'config.toml.bak.*')\" ] &&
    perl -e '
        local \$/; open my \$f, \"<:raw\", \$ARGV[0] or exit 1; my \$t = <\$f>; close \$f;
        exit((
            \$t =~ /^# Personal Codex configuration\$/m &&
            \$t =~ /^model = \"gpt-5\.4\"\$/m &&
            \$t =~ /^project_doc_max_bytes = 65536\$/m &&
            \$t =~ /^\[hooks\.state\]\$/m &&
            \$t =~ /^last_session = \"2026-12-30T00:00:00Z\"\$/m &&
            \$t =~ /^\[mcp_servers\.custom\]\$/m &&
            \$t =~ /^\[features\]\$/m &&
            \$t =~ /^multi_agent = true\$/m
        ) ? 0 : 1);
    ' '$H/.codex/config.toml'
"

setup_case config-profile-override
stage_user_and_rules "$H"
mkdir -p "$H/.codex" "$C/dotprofile"
cat > "$C/dotprofile/profile.json" <<'EOF'
{
  "version": 2,
  "codex": {
    "config": {
      "model": "gpt-5.4-codex",
      "features": {
        "custom_experimental": true
      }
    }
  }
}
EOF
run_script "AITOOLS_USER_REPO_PATH=$C/dotprofile" --
check "profile.json codex.config: merges defaults + profile overrides/additions" "
    [ '$CASE_RC' = 0 ] &&
    grep -qxF 'OK|codex config|created' '$C/summary' &&
    perl -e '
        local \$/; open my \$f, \"<:raw\", \$ARGV[0] or exit 1; my \$t = <\$f>; close \$f;
        exit((
            \$t =~ /^model = \"gpt-5\.4-codex\"\$/m &&
            \$t =~ /^project_doc_max_bytes = 65536\$/m &&
            \$t =~ /^\[features\]\$/m &&
            \$t =~ /^multi_agent = true\$/m &&
            \$t =~ /^custom_experimental = true\$/m
        ) ? 0 : 1);
    ' '$H/.codex/config.toml'
"

setup_case config-corrupt-safe-error
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
printf '[[[broken toml\n' > "$H/.codex/config.toml"
run_script --
check "corrupt config.toml: exit 1, ERROR recorded, corrupt file left untouched" \
    "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|codex config\|config\.toml not merged\|' '$C/summary' >/dev/null && grep -qxF '[[[broken toml' '$H/.codex/config.toml'"

# =========================================================================
# 9. --dry-run and AITOOLS_DRY_RUN=1
# =========================================================================
setup_case dryrun-flag
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
run_script -- --dry-run
check "dry-run (--dry-run): exit 0, dry-run summary rows, zero files written" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex agents|dry run (no files written)' '$C/summary' && grep -qxF 'OK|codex config|dry-run: would create' '$C/summary' && [ ! -e '$H/.codex/AGENTS.md' ] && [ ! -e '$H/.codex/config.toml' ]"

setup_case dryrun-env-no-dir
stage_user_and_rules "$H"
make_codex_bin "$C/bin/codex"
run_script "AITOOLS_DRY_RUN=1" --
check "dry-run (AITOOLS_DRY_RUN=1, bin only): exit 0, does NOT create ~/.codex" \
    "[ '$CASE_RC' = 0 ] && [ ! -e '$H/.codex' ] && grep -qxF 'OK|codex agents|dry run (no files written)' '$C/summary' && grep -qxF 'OK|codex config|dry-run: would create' '$C/summary'"

# =========================================================================
# 10. Unreadable ~/.aitools/rules directory (chmod 000) & symlinked AGENTS.md
# =========================================================================
setup_case unreadable-rules-dir
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
printf 'existing prior agents\n' > "$H/.codex/AGENTS.md"
chmod 000 "$H/.aitools/rules"
if [ -r "$H/.aitools/rules" ]; then
    chmod 755 "$H/.aitools/rules"
    printf 'SKIP unreadable-rules-dir (chmod 000 does not block reads in this environment)\n'
else
    run_script --
    chmod 755 "$H/.aitools/rules"
    check "unreadable harness rules dir: exit 1, ERROR cannot read harness rules, existing AGENTS.md preserved" \
        "[ '$CASE_RC' = 1 ] && grep -E '^ERROR\|codex agents\|cannot read harness rules\|' '$C/summary' >/dev/null && grep -qxF 'existing prior agents' '$H/.codex/AGENTS.md'"
fi

setup_case agents-symlink
stage_user_and_rules "$H"
mkdir -p "$H/.codex"
printf '# prior symlink target\n' > "$C/real-agents.md"
ln -s "$C/real-agents.md" "$H/.codex/AGENTS.md"
run_script --
check "agents-symlink: exit 0, OK 1 updated, symlink preserved, target updated" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex agents|1 updated' '$C/summary' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null && [ -L '$H/.codex/AGENTS.md' ] && grep -F 'Prefer simple, minimal solutions.' '$C/real-agents.md' >/dev/null && grep -F '<!-- rule: delegation.md -->' '$C/real-agents.md' >/dev/null"
run_script --
check "agents-symlink rerun: exit 0, OK 1 verified, zero ERROR" \
    "[ '$CASE_RC' = 0 ] && grep -qxF 'OK|codex agents|1 verified' '$C/summary' && ! grep -E '^ERROR\|' '$C/summary' >/dev/null"

printf '\n%d passed, %d failed (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
