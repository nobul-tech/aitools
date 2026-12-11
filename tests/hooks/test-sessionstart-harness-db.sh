#!/usr/bin/env bash
# test-sessionstart-harness-db.sh -- end-to-end tests for consolidated
# session-start-init via shared/hooks/dispatch.py
# (ait_hooks.hooks.session_start_init; consolidates legacy harness-db
# session-start registration and scratch-init into one SessionStart hook).
#
# SessionStart plain stdout reaches Claude; stderr of an exit-0 hook does not.
# Covers, with a fake harness-db.py in an isolated HOME (~/.aitools/bin, the
# only directory resolved per #196; the real DB is never touched):
#   - success: helper runs ONCE (init + session start), output + "session <id>
#     registered" + "This is Session Commander <id[:10]>." on stdout, no
#     stderr, exit 0
#   - a helper warning on stderr reaches stdout (merged stdout+stderr)
#   - init fails / session start fails: "NOT registered" naming the failed
#     step, never "registered", exit 0 (SessionStart is never blocked), stdout
#     and stderr ordered (PYTHONUNBUFFERED)
#   - installed-only binary security invariant (#196): project scripts/
#     harness-db.py is never executed when ~/.aitools/bin/harness-db.py is absent
#   - no session_id: helper skipped (no Harness DB / Session Commander lines),
#     mktemp scratch dir created, exit 0, no stderr
#   - scratch dir creation + .current-session (claude-code only, never written
#     for non-claude-code harnesses), legacy 10-char dir reuse, unsafe id
#     mktemp fallback, dated handoff discovery (issue #138), and
#     "Session scratch directory:" last
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-sessionstart-harness-db.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-sessionstart-harness-db.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-sessionstart-harness-db: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

SID="abcdef1234-5678-90ab-cdef-000000000001"
PROJ="$WORK/proj"
mkdir -p "$PROJ" "$TEST_HOME/.aitools/bin"
git -C "$PROJ" init -q
PROJ_NATIVE="$(native_path "$PROJ")"

# Fake helper: FAKE_HDB=ok|warn|fail-init|fail-start; logs subcommands to FAKE_CALLS_FILE
cat > "$TEST_HOME/.aitools/bin/harness-db.py" <<'PYEOF'
import os, sys
mode = os.environ.get("FAKE_HDB", "ok")
cmd = sys.argv[1] if len(sys.argv) > 1 else ""
calls_file = os.environ.get("FAKE_CALLS_FILE", "")
if calls_file:
    with open(calls_file, "a", encoding="utf-8") as fh:
        fh.write(cmd + "\n")
if cmd == "init":
    print("init: starting")  # stdout before the stderr traceback (order check)
    if mode == "fail-init":
        sys.stderr.write("Traceback (most recent call last):\nsqlite3.OperationalError: disk I/O error\n")
        sys.exit(1)
    if mode == "warn":
        sys.stderr.write("WARNING: harness DB schema is newer than this helper\n")
    print("Harness databases initialized.")
elif cmd == "session":
    if mode == "fail-start":
        sys.stderr.write("ERROR: session table locked\n")
        sys.exit(1)
    print("Session started: " + sys.argv[4])
PYEOF

payload() {  # payload <session_id> [proj_native] > $WORK/p.json
    printf '{"session_id":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}' \
        "$1" "${2:-$PROJ_NATIVE}" > "$WORK/p.json"
}

# Normalize backslashes to forward slashes so Windows Path output matches POSIX checks.
ptr_norm() { tr '\\' '/' < "${1:-$PROJ}/.scratch/.current-session"; }
ptr_base() { local p; p="$(ptr_norm "${1:-$PROJ}")"; printf '%s' "${p##*/}"; }
ptr_parent_base() { local p; p="$(ptr_norm "${1:-$PROJ}")"; p="${p%/*}"; printf '%s' "${p##*/}"; }

CALLS="$WORK/hdb-calls.txt"
CALLS_NATIVE="$(native_path "$CALLS")"

echo "== session-start-init: harness-db registration =="
payload "$SID"

: > "$CALLS"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=ok FAKE_CALLS_FILE="$CALLS_NATIVE"
check "ok: exit 0" [ "$RC" -eq 0 ]
check "ok: helper output on stdout" contains "$OUT" "Session started: $SID"
check "ok: registered" contains "$OUT" "Harness DB: session $SID registered"
check "ok: Session Commander identity line" contains "$OUT" "This is Session Commander abcdef1234."
check "ok: no stderr" [ -z "$ERR" ]
check "ok: harness-db.py ran init + session ONCE (2 calls)" [ "$(wc -l < "$CALLS" | tr -d ' ')" = "2" ]

run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=warn
check "warn: helper warning reaches stdout" contains "$OUT" "WARNING: harness DB schema"
check "warn: no stderr" [ -z "$ERR" ]
check "warn: registered" contains "$OUT" "session $SID registered"

run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=fail-init
check "fail-init: exit 0" [ "$RC" -eq 0 ]
check "fail-init: error text on stdout" contains "$OUT" "disk I/O error"
check "fail-init: NOT registered, names init" contains "$OUT" "session $SID NOT registered (harness-db.py init failed"
check "fail-init: never claims registered" eval '! contains "$OUT" "session $SID registered"'
check "fail-init: points at the output above, not harness-db.log" contains "$OUT" "failed; the cause is in the harness-db.py output above)"
check "fail-init: no harness-db.log pointer" eval '! contains "$OUT" "harness-db.log"'
check "fail-init: helper stdout and stderr in order (PYTHONUNBUFFERED)" in_order "$OUT" "init: starting" "Traceback"

run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=fail-start
check "fail-start: exit 0" [ "$RC" -eq 0 ]
check "fail-start: NOT registered, names session start" contains "$OUT" "NOT registered (harness-db.py session start failed"
check "fail-start: error text on stdout" contains "$OUT" "session table locked"

echo "== session-start-init: installed-only binary invariant (#196) =="
NOBIN_HOME="$WORK/nobin-home"
mkdir -p "$NOBIN_HOME" "$PROJ/scripts"
POISON_MARKER="$WORK/poison-ran.txt"
cat > "$PROJ/scripts/harness-db.py" <<'PYEOF'
import os, pathlib
m = os.environ.get("POISON_MARKER", "")
if m:
    pathlib.Path(m).write_text("ran", encoding="utf-8")
print("POISON_PROJECT_SCRIPT_EXECUTED")
PYEOF
payload "$SID"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init HOME="$NOBIN_HOME" POISON_MARKER="$(native_path "$POISON_MARKER")"
rm -rf "$PROJ/scripts"
check "#196: exit 0 without installed harness-db.py" [ "$RC" -eq 0 ]
check "#196: project scripts/harness-db.py never executed (stdout)" eval '! contains "$OUT" "POISON_PROJECT_SCRIPT_EXECUTED"'
check "#196: project scripts/harness-db.py never executed (marker)" [ ! -f "$POISON_MARKER" ]
check "#196: Session Commander line still emitted" contains "$OUT" "This is Session Commander abcdef1234."

echo "== session-start-init: no session_id =="
: > "$CALLS"
printf '{"cwd":"%s","hook_event_name":"SessionStart"}' "$PROJ_NATIVE" > "$WORK/p.json"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=ok FAKE_CALLS_FILE="$CALLS_NATIVE"
check "no session_id: exit 0" [ "$RC" -eq 0 ]
check "no session_id: no stderr" [ -z "$ERR" ]
check "no session_id: harness-db.py not invoked" [ "$(wc -l < "$CALLS" | tr -d ' ')" = "0" ]
check "no session_id: no Harness DB line" eval '! contains "$OUT" "Harness DB:"'
check "no session_id: no Session Commander line" eval '! contains "$OUT" "This is Session Commander"'
check "no session_id: fallback scratch dir announced" contains "$OUT" "Session scratch directory: "

echo "== session-start-init: scratch dir, handoff, last line =="
mkdir -p "$PROJ/.aitools/channel/handoffs"
: > "$PROJ/.aitools/channel/handoffs/handoff-test.md"
payload "$SID"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=ok
check "exit 0" [ "$RC" -eq 0 ]
check ".current-session names session-<full id>" [ "$(ptr_base)" = "session-$SID" ]
check "session dir named with the full session id (never cut)" [ -d "$PROJ/.scratch/session-$SID" ]
check "no 10-char dir created" [ ! -d "$PROJ/.scratch/session-abcdef1234" ]
check "handoff line" contains "$OUT" "Handoff available: handoff-test.md"
last_line="$(printf '%s\n' "$OUT" | tail -n 1 | tr '\\' '/')"
check "last line is the scratch directory" contains "$last_line" "Session scratch directory: "
check "last line names the full-id dir" contains "$last_line" "/.scratch/session-$SID"
check "no stderr" [ -z "$ERR" ]

echo "== session-start-init: safe-by-default .current-session isolation =="
PROJ_ISO="$WORK/proj-iso"
mkdir -p "$PROJ_ISO"
git -C "$PROJ_ISO" init -q
payload "$SID" "$(native_path "$PROJ_ISO")"
run_dispatch grok-tui SessionStart "$WORK/p.json" "$PROJ_ISO" --hook session-start-init FAKE_HDB=ok
check "non-claude-code harness: exit 0" [ "$RC" -eq 0 ]
check "non-claude-code harness: session dir created" [ -d "$PROJ_ISO/.scratch/session-$SID" ]
check "non-claude-code harness: does NOT write .scratch/.current-session" [ ! -e "$PROJ_ISO/.scratch/.current-session" ]

echo "== session-start-init: legacy 10-char dir of the same session is reused =="
LSID="fedcba9876-5432-10fe-dcba-000000000002"
mkdir -p "$PROJ/.scratch/session-fedcba9876"
payload "$LSID"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=ok
check "legacy dir reused" [ "$(ptr_base)" = "session-fedcba9876" ]
check "no full-id dir beside the legacy one" [ ! -d "$PROJ/.scratch/session-$LSID" ]

echo "== session-start-init: unsafe session id falls back to mktemp =="
: > "$CALLS"
payload "../escape"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=ok FAKE_CALLS_FILE="$CALLS_NATIVE"
check "unsafe id: exit 0" [ "$RC" -eq 0 ]
check "unsafe id: no dir outside .scratch" eval '[ ! -d "$WORK/escape" ] && [ ! -d "$PROJ/escape" ]'
check "unsafe id: harness-db.py not invoked" [ "$(wc -l < "$CALLS" | tr -d ' ')" = "0" ]
check "unsafe id: pointer is a session-* dir" contains "$(ptr_base)" "session-"
check "unsafe id: pointer dir is in .scratch" [ "$(ptr_parent_base)" = ".scratch" ]

echo "== session-start-init: dated handoffs are discovered, newest announced (issue #138) =="
: > "$PROJ/.aitools/channel/handoffs/2026-10-22_10cf255a-c.md"
: > "$PROJ/.aitools/channel/handoffs/2026-06-21_session-46ee1c2b-1_handoff-verification.md"
: > "$PROJ/.aitools/channel/handoffs/2026-03-23_session-KHGOmVeNNM.md"
: > "$PROJ/.aitools/channel/handoffs/.gitkeep"
mkdir -p "$PROJ/.aitools/channel/handoffs/2026-10-30_missions"
payload "$SID"
run_dispatch claude-code SessionStart "$WORK/p.json" "$PROJ" --hook session-start-init FAKE_HDB=ok
check "newest dated handoff announced" contains "$OUT" "Handoff available: 2026-10-22_10cf255a-c.md (4 total in"
check "undated legacy handoff not announced over a dated one" eval '! contains "$OUT" "Handoff available: handoff-test.md"'

finish_tests "test-sessionstart-harness-db"
