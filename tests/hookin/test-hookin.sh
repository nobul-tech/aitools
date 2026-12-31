#!/usr/bin/env bash
# test-hookin.sh -- tests for the deploy-harness hook-ins: aitools-install Step 8b
# and the deploy_configs loop of scripts/aitools (macOS/Linux)
#
# Each case builds a fixture aitools repo (git) whose scripts/ holds copies of the
# real aitools-install.sh, aitools, aitools-lib.sh and deploy-harness.sh (guards
# intact), plus stub setup scripts (they record that they ran) and a stub config
# writer (it records its arguments). Everything runs under an isolated HOME in a
# temp directory, removed on exit; `claude` and `node` are stubs on PATH so the
# installer installs and updates nothing. The real HOME and the real repos are
# never touched.
# Cases:
#   static   -- installer has no ~/.aitools/bin step; Step 8b sits between Step 8
#               (Node) and Step 9 on both platforms; the sync deploy lists (one in
#               scripts/aitools, one in aitools.ps1) start with deploy-harness and no
#               longer list setup-user-config (file checks of both platforms' files)
#   install  -- deploy-harness runs once, bin is deployed by it, one run id in
#               deploy.jsonl, the writer runs once (Step 5); Step 8b passes
#               --skip-config (OK "config.json" "n/a (written by installer)")
#   install no Step 5 -- the repos path is unusable, Step 5 skips the writer:
#               Step 8b runs it (bare, once) and passes no --skip-config
#   install exit 1 -- a deploy-harness error (manifest path is a directory):
#               deploy-harness's own ERROR row and no second one from the relay,
#               the install continues, exit 1
#   install abort  -- [x]abort at a review menu (pty): exit 2, Step 9 not reached
#   loop     -- deploy_configs (extracted from scripts/aitools): writer runs once,
#               deploy-harness first, the other 7 scripts run
#   loop exit 1 / loop abort (pty) -- as for the installer
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness runs on macOS/Linux and refuses Windows: install
# (aitools-install.sh, deploy-harness.sh carry the POSIX guard) and the loop's
# .sh list. tests/hookin/test-hookin.ps1 is the Windows harness: Deploy-Configs /
# Invoke-HarnessStep (aitools.ps1, aitools-install.ps1) with native pwsh
# (scripts/aitools has no Windows branch: on Windows it forwards to aitools.ps1). No
# sh-vs-ps1 parity is asserted here, so there are no golden files.
# Interactive cases use tests/managed-files/pty-run.py (python3); skipped
# without it. Exit 1 if any case fails.
#
# Usage: bash tests/hookin/test-hookin.sh [--bash-only] [--help]
#   --bash-only  accepted for compatibility: the harness always runs only .sh

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment), so neither a uname shim
# on PATH nor an exported OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/hookin/test-hookin.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/hookin/test-hookin.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'next if $. == 1; last unless /^#/; s/^# ?//; print' "$0"
    exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/platform-lib.sh
. "$ROOT/tests/lib/platform-lib.sh"
LANG_RUN=sh
PTY="$ROOT/tests/managed-files/pty-run.py"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS=0
FAIL=0
SKIP=0
HAVE_PTY=true
command -v python3 >/dev/null 2>&1 || HAVE_PTY=false
[ -f "$PTY" ] || HAVE_PTY=false

check() {  # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"; PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1))
        if [ -n "${C:-}" ] && [ -f "$C/out" ]; then
            perl -pe 's/\e\[[0-9;]*m//g; s/^/      | /' "$C/out" | tail -n 30
        fi
    fi
}
skip() { printf 'SKIP %s\n' "$1"; SKIP=$((SKIP + 1)); }

gitc() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

DEPLOY_STUBS="setup-user-claude setup-user-opencode setup-user-agents setup-user-cursor setup-user-antigravity setup-user-codex setup-user-mcp setup-user-skills setup-cursor-ide-mcp setup-user-settings setup-user-hooks"

# setup_case NAME: fixture repo ($R), HOME ($H), stub bin ($B)
setup_case() {
    C="$TMP_ROOT/$1"; R="$C/repo"; H="$C/home"; B="$C/bin"
    mkdir -p "$R/scripts" "$R/reference" "$R/shared/hooks" "$R/shared/rules" \
        "$H/.aitools" "$B" "$C/repos"
    cp "$ROOT/scripts/aitools-install.sh" "$ROOT/scripts/aitools" "$ROOT/scripts/aitools-lib.sh" \
        "$ROOT/scripts/deploy-harness.sh" "$R/scripts/"
    # Stub config writer: records its arguments (the installer passes flags at Step 5;
    # deploy-harness calls it bare)
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "called $*" >> "$HOME/writer-calls"\nexit 0\n' \
        > "$R/scripts/setup-user-config.sh"
    for s in $DEPLOY_STUBS; do
        printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s" >> "$HOME/calls"\nexit 0\n' "$s" > "$R/scripts/$s.sh"
    done
    for f in harness-db.py read-session.py read-session-full.py ait-harvest.py register-hooks.py; do
        printf '#!/usr/bin/env python3\nprint("%s")\n' "$f" > "$R/scripts/$f"
        chmod +x "$R/scripts/$f"
    done
    printf '# Harness\n\nsource text\n' > "$R/reference/harness.md"
    printf '#!/usr/bin/env bash\necho hook\n' > "$R/shared/hooks/h1.sh"; chmod +x "$R/shared/hooks/h1.sh"
    printf 'shared rule\n' > "$R/shared/rules/r1.md"
    # rules come from shared/rules only (deploy-harness, commander 2026-11-06)
    printf 'project rule\n' > "$R/shared/rules/p1.md"
    git -C "$R" init -q
    gitc -C "$R" add -A
    gitc -C "$R" commit -q -m fixture
    printf '{\n  "version": 3,\n  "reposPath": "%s",\n  "repoPath": "%s"\n}\n' "$C/repos" "$R" \
        > "$H/.aitools/config.json"
    printf '#!/usr/bin/env bash\ncase "$1" in\n  --version) echo "9.9.9 (stub)" ;;\n  update) echo "already up to date" ;;\nesac\nexit 0\n' > "$B/claude"
    printf '#!/usr/bin/env bash\necho v22.0.0\n' > "$B/node"
    chmod +x "$B/claude" "$B/node"
}

# add_harness_error: pre-create the rules manifest path as a directory so
# deploy-harness emits its own deterministic ERROR row and exits 1
add_harness_error() {
    mkdir -p "$H/.aitools/rules/.aitools-rules-manifest"
}

# run_env [input] -- CMD...: run CMD under the case HOME (stdin /dev/null, or a pty
# with input). CRs (a pty writes CRLF) are removed from the files the checks read.
run_env() {
    local input="$1" f; shift
    [ "${1:-}" = "--" ] && shift
    : > "$C/summary"
    : > "$H/calls"
    if [ -z "$input" ]; then
        env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID -u AITOOLS_SUPPRESS_SUMMARY_DISPLAY \
            HOME="$H" PATH="$B:$PATH" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
            "$@" < /dev/null > "$C/out" 2>&1
        echo $? > "$C/rc"
    else
        env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID -u AITOOLS_SUPPRESS_SUMMARY_DISPLAY \
            HOME="$H" PATH="$B:$PATH" AITOOLS_LOG_DIR="$C/logs" AITOOLS_SUMMARY_FILE="$C/summary" \
            python3 "$PTY" --input "$input" --log "$C/out" -- "$@"
        echo $? > "$C/rc"
    fi
    for f in "$C/out" "$C/summary" "$H/calls" "$H/writer-calls"; do
        if [ -f "$f" ]; then perl -pi -e 's/\r//g' "$f"; fi
    done
    LOG="$C/logs/deploy.log"
    [ -f "$LOG" ] || : > "$LOG"
}

run_install() {  # run_install [input] [repos path]
    # SUPPRESS: as under `aitools install` -- show_summary would render and delete the file
    run_env "${1:-}" -- env AITOOLS_SUPPRESS_SUMMARY_DISPLAY=1 bash "$R/scripts/aitools-install.sh" --skip-gh-auth --skip-drive-detection --repos-path "${2:-$C/repos}"
}

# The loop driver: deploy_abort + deploy_configs extracted from scripts/aitools
# (top-level functions inside main()), run with the lib loaded as aitools loads it.
LOOP_FUNCS="$TMP_ROOT/loop-funcs.sh"
perl -ne 'print if /^deploy_abort\(\) \{/ .. /^\}/; print if /^deploy_configs\(\) \{/ .. /^\}/' \
    "$ROOT/scripts/aitools" > "$LOOP_FUNCS"
LOOP_DRIVER="$TMP_ROOT/loop-driver.sh"
cat > "$LOOP_DRIVER" <<'EOF'
#!/usr/bin/env bash
# loop-driver.sh SCRIPTS_DIR FUNCS -- run deploy_configs SCRIPTS_DIR as scripts/aitools does
source "$1/aitools-lib.sh"
logging_init "aitools"
LOG_DISPLAY="$LOG_FILE"
dry_run=false
force=false
show_cloud_mcp() { :; }
source "$2"
deploy_configs "$1"
printf 'LOOP rc=%s aborted=%s\n' "$?" "$deploy_aborted"
EOF

run_loop() {  # run_loop [input]
    run_env "${1:-}" -- bash "$LOOP_DRIVER" "$R/scripts" "$LOOP_FUNCS"
}

rc() { cat "$C/rc"; }
row() { grep -qxF "$1" "$C/summary"; }
row_re() { grep -qE "$1" "$C/summary"; }
calls() { perl -pe 's/\n/ /' "$H/calls"; }
count() { grep -c -- "$1" "$2"; }   # count LINES-MATCHING FILE

ALL_STUBS="setup-user-claude setup-user-opencode setup-user-agents setup-user-cursor setup-user-antigravity setup-user-codex setup-user-mcp setup-cursor-ide-mcp setup-user-skills setup-user-settings setup-user-hooks "
LOOP_STUBS="setup-user-claude setup-user-opencode setup-user-agents setup-user-cursor setup-user-antigravity setup-user-codex setup-user-mcp setup-cursor-ide-mcp setup-user-skills setup-user-settings setup-user-hooks "

# ---------------------------------------------------------------------------
# Static checks (both platforms' files; file reads)
# ---------------------------------------------------------------------------
C=""
check "static: aitools-install.sh Step 23 passes --skip-config after Step 12 ran the writer" \
    "grep -qE '^ +run_harness_step \"\\\$SCRIPT_DIR/deploy-harness.sh\" --skip-config ' '$ROOT/scripts/aitools-install.sh' && grep -qE '^ +CONFIG_WRITER_RAN=true\$' '$ROOT/scripts/aitools-install.sh'"
check "static: aitools-install.ps1 Step 23 passes SkipConfig after Step 12 ran the writer" \
    "grep -qF 'if (\$configWriterRan) { @{ SkipConfig = \$true } }' '$ROOT/scripts/aitools-install.ps1' && grep -qE '^ +\\\$configWriterRan = \\\$true' '$ROOT/scripts/aitools-install.ps1'"
for f in aitools-install.sh aitools-install.ps1; do
    check "static: $f has no harness bin step" \
        "! grep -qE 'harness bin|_hbin_deployed|hbinDeployed' '$ROOT/scripts/$f'"
    check "static: $f Step 23 between Step 22 (Google Chrome) and Step 24 (Deploy configurations)" \
        "perl -ne '\$a=\$. if /Step 22: Google Chrome/; \$b=\$. if /Step 23: Deployed harness\"/; \$c=\$. if /Step 24: Deploy configurations/; END { exit((\$a && \$b && \$c && \$a < \$b && \$b < \$c) ? 0 : 1) }' '$ROOT/scripts/$f'"
done
# scripts/aitools has one deploy list, the .sh one: on Windows it forwards to
# aitools.ps1 before its library loads, so its Windows (.ps1) list is gone (A3-F2)
check "static: aitools deploy list starts with deploy-harness, no setup-user-config" \
    "[ \"\$(grep -cE '^ +local deploy_scripts=' '$ROOT/scripts/aitools')\" = 1 ] && grep -qE '^ +local deploy_scripts=\"deploy-harness\.sh ' '$ROOT/scripts/aitools' && ! grep -qE '^ +local deploy_scripts=.*setup-user-config' '$ROOT/scripts/aitools'"
check "static: aitools.ps1 deploy list starts with deploy-harness, no setup-user-config" \
    "grep -qE '^ +\\\$deployScripts = @\\(\"deploy-harness\.ps1\", ' '$ROOT/scripts/aitools.ps1' && ! grep -qE '^ +\\\$deployScripts = .*setup-user-config' '$ROOT/scripts/aitools.ps1'"
check "static: loop functions extracted" "grep -q '^deploy_abort() {' '$LOOP_FUNCS' && grep -q '^deploy_configs() {' '$LOOP_FUNCS'"

# ---------------------------------------------------------------------------
# Installer (aitools-install.sh: macOS/Linux; its guard refuses Windows, where
# the Windows harness tests Invoke-HarnessStep)
# ---------------------------------------------------------------------------
setup_case install
run_install
check "install: exit 0" "[ \"\$(rc)\" = 0 ]"
check "install: Step 23 runs once, after Step 22 and before Step 24" \
    "perl -ne '\$n++ if /\] Step 23: Deployed harness\$/; \$a=\$. if /Step 22: Google Chrome/ && !\$a; \$b=\$. if /Step 23: Deployed/ && !\$b; \$c=\$. if /Step 24: Deploy configurations/ && !\$c; END { exit((\$n == 1 && \$a < \$b && \$b < \$c) ? 0 : 1) }' '$C/out'"
check "install: deploy-harness ran once (one summary row)" "[ \"\$(count '|harness files|' '$C/summary')\" = 1 ] && row 'OK|harness files|9 added'"
check "install: bin deployed by deploy-harness, executable" \
    "[ -x '$H/.aitools/bin/harness-db.py' ] && [ -x '$H/.aitools/bin/read-session.py' ] && [ -x '$H/.aitools/bin/read-session-full.py' ] && [ -x '$H/.aitools/bin/ait-harvest.py' ] && [ -x '$H/.aitools/bin/register-hooks.py' ]"
check "install: no harness bin row" "! grep -q 'harness bin' '$C/summary'"
check "install: writer runs once, at Step 12 (flags); not inside Step 23" \
    "[ \"\$(count '^called --repos-path' '$H/writer-calls')\" = 1 ] && [ \"\$(wc -l < '$H/writer-calls' | tr -d ' ')\" = 1 ]"
check "install: Step 23 config row n/a (written by installer)" "row 'OK|config.json|n/a (written by installer)'"
check "install: deploy-harness lines relayed to deploy.jsonl" "grep -q '\"script\":\"deploy-harness\"' '$C/logs/deploy.jsonl'"
check "install: one run id in deploy.jsonl" \
    "perl -ne '\$r{\$1}=1 if /\"run_id\":\"([^\"]*)\"/; END { exit(keys(%r) == 1 ? 0 : 1) }' '$C/logs/deploy.jsonl'"
check "install: Step 24 scripts ran" "[ \"\$(calls)\" = '$ALL_STUBS' ]"
run_install
check "install rerun: verified" "[ \"\$(rc)\" = 0 ] && row 'OK|harness files|9 verified'"

setup_case install-nostep12
printf 'not a directory\n' > "$C/blocker"
run_install "" "$C/blocker/repos"
check "install no Step 12: writer not run at Step 12, run once bare inside Step 23" \
    "grep -q 'Step 12: skipped' '$C/out' && [ \"\$(count '^called \$' '$H/writer-calls')\" = 1 ] && [ \"\$(wc -l < '$H/writer-calls' | tr -d ' ')\" = 1 ]"
check "install no Step 12: no n/a config row, deploy-harness ran" \
    "! grep -q '^OK|config.json|n/a' '$C/summary' && row 'OK|harness files|9 added'"

# The manifest-is-a-directory error is deploy-harness's own error, recorded at
# the source; the relay counts the failed child (exit 1) but records no second
# ERROR (logging.md 8.3)
ERR_ROW_RE='^ERROR\|harness files\|rules manifest not written\|.*/\.aitools/rules/\.aitools-rules-manifest is a directory$'
setup_case install-err
add_harness_error
run_install
check "install exit 1: one ERROR row (deploy-harness's own), install continued, exit 1" \
    "[ \"\$(rc)\" = 1 ] && row_re '$ERR_ROW_RE' && [ \"\$(count '^ERROR|harness files|' '$C/summary')\" = 1 ] && grep -q 'Step 24: Deploy configurations' '$C/out' && [ \"\$(calls)\" = '$ALL_STUBS' ]"

if $HAVE_PTY; then
    setup_case install-abort
    run_install
    printf 'local edit\n' > "$H/.aitools/hooks/h1.sh"
    run_install 'x\n'
    check "install abort: exit 2, Step 24 not run" \
        "[ \"\$(rc)\" = 2 ] && ! grep -q 'Step 24: Deploy configurations' '$C/out' && [ ! -s '$H/calls' ]"
    # one WARN record, by the relay (--abort-warn); no ERROR record (logging.md 8.3)
    check "install abort: one WARN row, no ERROR row, file unchanged" \
        "row 'WARN|harness files|aborted by user' && [ \"\$(count '^WARN|harness files|' '$C/summary')\" = 1 ] && [ \"\$(count '^ERROR|harness files|' '$C/summary')\" = 0 ] && grep -qx 'local edit' '$H/.aitools/hooks/h1.sh'"
else
    skip "install abort (no python3 / pty-run.py)"
fi

# ---------------------------------------------------------------------------
# deploy_configs (scripts/aitools sync loop): its one list, the .sh list. The
# Windows harness tests Deploy-Configs (aitools.ps1) instead.
# ---------------------------------------------------------------------------
setup_case loop
run_loop
check "loop ($LANG_RUN list): rc 0, not aborted" "grep -qx 'LOOP rc=0 aborted=false' '$C/out'"
check "loop ($LANG_RUN list): writer runs once (inside deploy-harness)" \
    "[ \"\$(wc -l < '$H/writer-calls' | tr -d ' ')\" = 1 ] && [ \"\$(count '^called \$' '$H/writer-calls')\" = 1 ]"
check "loop ($LANG_RUN list): deploy-harness first, then the 7 scripts" \
    "[ \"\$(calls)\" = '$LOOP_STUBS' ] && row 'OK|harness files|9 added'"
check "loop: deploy-harness lines relayed to deploy.jsonl" "grep -q '\"script\":\"deploy-harness\"' '$C/logs/deploy.jsonl'"

setup_case loop-err
add_harness_error
run_loop
check "loop ($LANG_RUN list) exit 1: one error counted, one ERROR row (deploy-harness's own), the 7 scripts ran" \
    "grep -qx 'LOOP rc=1 aborted=false' '$C/out' && row_re '$ERR_ROW_RE' && [ \"\$(count '^ERROR|harness files|' '$C/summary')\" = 1 ] && [ \"\$(calls)\" = '$LOOP_STUBS' ]"

if $HAVE_PTY; then
    setup_case loop-abort
    run_loop
    printf 'local edit\n' > "$H/.aitools/rules/p1.md"
    run_loop 'x\n'
    check "loop ($LANG_RUN list) abort: aborted, no later script ran, one WARN row, no ERROR row" \
        "grep -q 'LOOP rc=0 aborted=true' '$C/out' && [ ! -s '$H/calls' ] && row 'WARN|harness files|aborted by user' && [ \"\$(count '^WARN|harness files|' '$C/summary')\" = 1 ] && [ \"\$(count '^ERROR|harness files|' '$C/summary')\" = 0 ]"
else
    skip "loop abort (no python3 / pty-run.py)"
fi

printf '\n%s passed, %s failed, %s skipped (%s: %s scripts)\n' "$PASS" "$FAIL" "$SKIP" "$TEST_PLATFORM" "$LANG_RUN"
if [ "$FAIL" -gt 0 ]; then exit 1; fi
exit 0
