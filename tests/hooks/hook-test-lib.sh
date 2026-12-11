#!/usr/bin/env bash
# hook-test-lib.sh -- shared helpers for tests/hooks/test-*.sh (sourced, not run).
#
# Provides: REPO, HOOKS, DISPATCH (shared/hooks/dispatch.py), WORK (temp dir,
# removed on exit), TEST_HOME (an isolated HOME under WORK), TEST_TMP (an
# isolated temp dir under WORK for TMPDIR/TEMP/TMP), NOGIT (a cwd that is not
# a git repo, so hooks write no telemetry into a real session dir), BASH_BIN
# (AITOOLS_TEST_BASH, default bash), PYBIN (python3 or python 3.10+ with
# json + sqlite3, "" if none), ok / bad / skip counters, run_hook,
# run_dispatch, json_ctx, ctx_is, ctx_has, native_path, finish_tests.
# Hooks always run with HOME=TEST_HOME and TMPDIR/TEMP/TMP=TEST_TMP: they write
# ~/.aitools/logs and per-session state under temp dirs, never the real ones.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible.

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOKS="$REPO/shared/hooks"
DISPATCH="$HOOKS/dispatch.py"
WORK="$(mktemp -d)"
_hook_test_cleanup() { cd / && rm -rf "$WORK"; }
trap _hook_test_cleanup EXIT
TEST_HOME="$WORK/home"
TEST_TMP="$WORK/tmp"
NOGIT="$WORK/nogit"
mkdir -p "$TEST_HOME" "$NOGIT" "$TEST_TMP"
BASH_BIN="${AITOOLS_TEST_BASH:-bash}"

# Same interpreter choice as the hooks: python3, else python (3.10+ with
# json + sqlite3). A python that cannot import json + sqlite3 or is older
# than 3.10 (e.g. the Windows Store alias or macOS system python) is skipped
# so the loop keeps searching.
PYBIN=""
for _py in python3 python; do
    if command -v "$_py" >/dev/null 2>&1; then
        if "$_py" -c "import json, sqlite3, sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)" >/dev/null 2>&1; then
            PYBIN="$_py"
            break
        fi
    fi
done

PASS=0
FAIL=0
SKIP=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  {  # on failure, also show the last hook run's exit code and output
    FAIL=$((FAIL + 1))
    printf '  FAIL %s\n' "$1"
    printf '       last run: rc=%s stdout=%.300s\n' "$RC" "$OUT"
    printf '       stderr=%.300s\n' "$ERR"
}
skip() { SKIP=$((SKIP + 1)); printf '  skip %s\n' "$1"; }
SKIP_RC=3  # a check command returns this when it cannot verify (no JSON parser)
check() {  # check <description> <command...>: ok on 0, skip on SKIP_RC, else FAIL
    local d="$1" rc=0
    shift
    "$@" || rc=$?
    if [ "$rc" -eq 0 ]; then
        ok "$d"
    elif [ "$rc" -eq "$SKIP_RC" ]; then
        skip "$d (no JSON parser: python3/python or perl JSON::PP)"
    else
        bad "$d"
    fi
}

OUT=""
ERR=""
RC=0
# run_hook <hook file> <payload file> <cwd> [VAR=value ...]
#   -> RC (exit code), OUT (stdout), ERR (stderr). HOME (and USERPROFILE,
#   which Windows Python's Path.home() reads) is TEST_HOME and TMPDIR/TEMP/TMP
#   point to TEST_TMP unless overridden by VAR=value assignments.
run_hook() {
    local hook="$1" payload="$2" dir="$3"
    shift 3
    RC=0
    (cd "$dir" && env \
        HOME="$TEST_HOME" \
        USERPROFILE="$(native_path "$TEST_HOME")" \
        TMPDIR="$TEST_TMP" \
        TEMP="$(native_path "$TEST_TMP")" \
        TMP="$(native_path "$TEST_TMP")" \
        ${1+"$@"} "$BASH_BIN" "$hook" \
        < "$payload" > "$WORK/out.txt" 2> "$WORK/err.txt") || RC=$?
    OUT="$(tr -d '\r' < "$WORK/out.txt")"
    ERR="$(tr -d '\r' < "$WORK/err.txt")"
}

# run_dispatch <harness> <event> <payload file> <cwd> [--group <g> | --hook <id> | --hooks-root <dir> | VAR=value ...]
#   -> RC (exit code), OUT (stdout), ERR (stderr).
#   Invokes shared/hooks/dispatch.py via PYBIN with isolated HOME/USERPROFILE
#   and TMPDIR/TEMP/TMP, clearing Cursor/Grok compat dedup and ambient harness
#   env vars before applying caller VAR=value overrides. If caller passes
#   HOME=<path> without USERPROFILE=..., USERPROFILE is synced automatically
#   via native_path so Windows Python resolve_home() sees the override.
run_dispatch() {
    local harness="$1" event="$2" payload="$3" dir="$4"
    shift 4
    if [ -z "$PYBIN" ]; then
        RC=127
        OUT=""
        ERR="run_dispatch: Python 3.10+ with json and sqlite3 not found"
        return 0
    fi
    local -a dargs env_args
    dargs=(--harness "$harness" --event "$event")
    env_args=()
    local custom_home="" has_userprofile=0
    local custom_tmp="" has_temp=0 has_tmp=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --group|--hook)
                dargs+=("$1" "$2")
                shift 2
                ;;
            --hooks-root)
                dargs+=("--hooks-root" "$(native_path "$2")")
                shift 2
                ;;
            *=*)
                case "$1" in
                    HOME=*)
                        custom_home="${1#HOME=}"
                        env_args+=("$1")
                        ;;
                    USERPROFILE=*)
                        has_userprofile=1
                        env_args+=("$1")
                        ;;
                    TMPDIR=*)
                        custom_tmp="${1#TMPDIR=}"
                        if [ -n "$custom_tmp" ]; then
                            env_args+=("TMPDIR=$(native_path "$custom_tmp")")
                        else
                            env_args+=("TMPDIR=")
                        fi
                        ;;
                    TEMP=*)
                        has_temp=1
                        env_args+=("$1")
                        ;;
                    TMP=*)
                        has_tmp=1
                        env_args+=("$1")
                        ;;
                    *)
                        env_args+=("$1")
                        ;;
                esac
                shift
                ;;
            *)
                dargs+=("$1")
                shift
                ;;
        esac
    done
    if [ -n "$custom_home" ] && [ "$has_userprofile" -eq 0 ]; then
        env_args+=("USERPROFILE=$(native_path "$custom_home")")
    fi
    if [ -n "$custom_tmp" ] && [ "$has_temp" -eq 0 ]; then
        env_args+=("TEMP=$(native_path "$custom_tmp")")
    fi
    if [ -n "$custom_tmp" ] && [ "$has_tmp" -eq 0 ]; then
        env_args+=("TMP=$(native_path "$custom_tmp")")
    fi
    RC=0
    (cd "$dir" && env \
        HOME="$TEST_HOME" \
        USERPROFILE="$(native_path "$TEST_HOME")" \
        TMPDIR="$(native_path "$TEST_TMP")" \
        TEMP="$(native_path "$TEST_TMP")" \
        TMP="$(native_path "$TEST_TMP")" \
        CURSOR_PLUGIN_ROOT="" \
        CURSOR_VERSION="" \
        CURSOR_PROJECT_DIR="" \
        GROK_HOOK_EVENT="" \
        GROK_SESSION_ID="" \
        CLAUDE_PROJECT_DIR="" \
        AITOOLS_LOG_DIR="" \
        AITOOLS_DEPLOY_IN_PROGRESS="" \
        ${env_args[@]+"${env_args[@]}"} \
        "$PYBIN" "$(native_path "$DISPATCH")" "${dargs[@]}" \
        < "$payload" > "$WORK/out.txt" 2> "$WORK/err.txt") || RC=$?
    OUT="$(tr -d '\r' < "$WORK/out.txt")"
    ERR="$(tr -d '\r' < "$WORK/err.txt")"
}

# json_ctx <event>: OUT must be exactly one JSON object whose
# hookSpecificOutput.hookEventName is <event>. Writes additionalContext (or
# permissionDecisionReason when there is no additionalContext) to
# $WORK/ctx.txt. Returns 0 on success, 1 on failure, 2 when no JSON parser
# is available (the caller skips).
json_ctx() {
    local event="$1"
    # HOOK_TEST_NO_JSON=1 simulates a machine without a parser (lib self-test)
    if [ "${HOOK_TEST_NO_JSON:-0}" = "1" ]; then
        return 2
    fi
    if [ -n "$PYBIN" ]; then
        printf '%s' "$OUT" | "$PYBIN" -c '
import json, sys
event = sys.argv[1]
try:
    obj = json.loads(sys.stdin.buffer.read().decode("utf-8"))
except (ValueError, UnicodeDecodeError):
    sys.exit(1)
if not isinstance(obj, dict):
    sys.exit(1)
h = obj.get("hookSpecificOutput")
if not isinstance(h, dict) or h.get("hookEventName") != event:
    sys.exit(1)
v = h.get("additionalContext", h.get("permissionDecisionReason", ""))
sys.stdout.buffer.write((v if isinstance(v, str) else "").encode("utf-8"))
' "$event" > "$WORK/ctx.txt"
        return $?
    fi
    if perl -MJSON::PP -e 1 >/dev/null 2>&1; then
        printf '%s' "$OUT" | PERLIO=:perlio perl -MJSON::PP -0777 -e '
            binmode(STDIN);
            binmode(STDOUT);
            my $j = eval { JSON::PP->new->utf8(1)->decode(<STDIN>) } or exit 1;
            ref $j eq "HASH" or exit 1;
            my $h = $j->{hookSpecificOutput} or exit 1;
            exit 1 unless ($h->{hookEventName} // "") eq $ARGV[0];
            my $v = $h->{additionalContext} // $h->{permissionDecisionReason} // "";
            utf8::encode($v);
            print $v;
        ' "$event" > "$WORK/ctx.txt"
        return $?
    fi
    return 2
}

# ctx_is <event> <expected text>: json_ctx passes and the context equals the text
ctx_is() {
    local rc=0
    json_ctx "$1" || rc=$?
    if [ "$rc" -eq 2 ]; then
        return "$SKIP_RC"  # no JSON parser here: check counts it as skip, never ok
    fi
    [ "$rc" -eq 0 ] && [ "$(cat "$WORK/ctx.txt")" = "$2" ]
}

# ctx_has <event> <substring>: json_ctx passes and the context contains it
ctx_has() {
    local rc=0
    json_ctx "$1" || rc=$?
    if [ "$rc" -eq 2 ]; then
        return "$SKIP_RC"  # no JSON parser here: check counts it as skip, never ok
    fi
    [ "$rc" -eq 0 ] && case "$(cat "$WORK/ctx.txt")" in *"$2"*) true ;; *) false ;; esac
}

# native_path <path>: the path as Claude Code would send it in a payload.
# On Windows Git Bash that is a Windows path (mixed form C:/..., JSON-safe):
# a native program such as Windows Python cannot open an MSYS /tmp/... path.
native_path() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -m "$1"
    else
        printf '%s' "$1"
    fi
}

contains() { case "$1" in *"$2"*) true ;; *) false ;; esac; }
# in_order <text> <first> <second>: both occur and <first> comes before <second>
in_order() {
    case "$1" in *"$2"*"$3"*) true ;; *) false ;; esac
}
quiet0() { [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; }  # exit 0, no output

finish_tests() {
    printf '\n%s: %d passed, %d failed, %d skipped (bash: %s)\n' \
        "$1" "$PASS" "$FAIL" "$SKIP" "$("$BASH_BIN" -c 'echo $BASH_VERSION')"
    [ "$FAIL" -eq 0 ]
}
