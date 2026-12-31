#!/usr/bin/env bash
# test-hooks-smoke.sh -- end-to-end smoke tests driving shared/hooks/dispatch.py
# for the aitools hooks whose output channel was audited (HOOK2-AUDIT,
# 2026-10-28) and migrated to shared/hooks/ait_hooks/ (Task 16).
#
# Each hook gets a clean input (expected exit and output) and, where it has
# one, its guidance/violation case, checked on the channel Claude Code reads:
#   standing-order-guard    PreToolUse  exit 2 + stderr on a violation; exempt sed -n;
#                                       same decision when log dir / events.jsonl unusable;
#                                       observe mode exits 0 with additionalContext + log
#   blocked-subagent-guard  PreToolUse  exit 0 + permissionDecision deny JSON for
#                                       claude-code-guide and Explore; silent on general-purpose
#   command-channel-stop    Stop        exit 2 + stderr on a pending directive; silent after ack
#   intelligence-stop       Stop        exit 2 + stderr on new intelligence; silent after marker
#   harness-db-sessionend   SessionEnd  exit 0 even when helper fails; logs failed subcommands
#   tool-ops-session-audit  SessionEnd  exit 0, runs deployed tool-ops.json probes, logs JSONL
#   session-archive, harvest-session (SessionEnd), session-catchup (SessionStart):
#                                       exit 0, no output, fallback log line without ait-harvest.py
# Retired (Q-HAK-1): failure-mode-identity-stop and failure-mode-verify-stop stubs removed.
# NOT run: dashboard-serve (it starts the aitools CLI or a server).
# All hooks run via dispatch.py with an isolated HOME and TMPDIR/TEMP/TMP and,
# unless a case needs a repo, a cwd that is not a git repo (no telemetry into a
# real session dir).
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-hooks-smoke.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-hooks-smoke.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-hooks-smoke: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

P="$WORK/p.json"
SID="feedc0ffee-1111-2222-3333-444455556666"
PREFIX="feedc0ffee"

echo "== standing-order-guard =="
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard
check "clean: exit 0, no output" quiet0

printf '{"tool_name":"Bash","tool_input":{"command":"git status && git log"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard
check "&&: exit 2" [ "$RC" -eq 2 ]
check "&&: reason on stderr" contains "$ERR" "Don't use '&&'"
check "&&: no stdout" [ -z "$OUT" ]

printf '{"tool_name":"Bash","tool_input":{"command":"sed -n 1,5p file.txt"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard
check "sed -n exemption: exit 0, no output" quiet0

printf '{"tool_name":"Bash","tool_input":{"command":"sed -i s/a/b/ file.txt"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard
check "sed -i: exit 2" [ "$RC" -eq 2 ]

# Log writes are fail-safe (reference/logging.md section 5): an unusable log
# directory must not change the exit code or the decision.
BADHOME="$WORK/home-aitools-file"
mkdir -p "$BADHOME"
printf 'not a dir\n' > "$BADHOME/.aitools"  # ~/.aitools/logs cannot be created
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard HOME="$BADHOME"
check "~/.aitools a file, clean: exit 0, no output" quiet0

printf '{"tool_name":"Bash","tool_input":{"command":"git status && git log"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard HOME="$BADHOME"
check "~/.aitools a file, &&: exit 2" [ "$RC" -eq 2 ]
check "~/.aitools a file, &&: reason on stderr" contains "$ERR" "Don't use '&&'"
check "~/.aitools a file, &&: no Traceback on stderr" eval '! contains "$ERR" "Traceback"'
check "~/.aitools a file, &&: no FileExistsError on stderr" eval '! contains "$ERR" "FileExistsError"'

# Observe mode: temp hooks-root with standing-order-guard switched to observe on claude-code
OBS_ROOT="$WORK/obs-hooks-root"
mkdir -p "$OBS_ROOT"
"$PYBIN" -c '
import json, pathlib, sys
src = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
data = json.loads(src.read_text(encoding="utf-8"))
for entry in data.get("hooks", []):
    if entry.get("id") == "standing-order-guard":
        entry["mode"] = {"claude-code": "observe", "default": "observe"}
dst.write_text(json.dumps(data, indent=2), encoding="utf-8")
' "$(native_path "$HOOKS/hooks-manifest.json")" "$(native_path "$OBS_ROOT/hooks-manifest.json")"
OBSHOME="$WORK/home-observe"
mkdir -p "$OBSHOME"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard --hooks-root "$OBS_ROOT" HOME="$OBSHOME"
check "observe, writable log: exit 0" [ "$RC" -eq 0 ]
check "observe, writable log: PreToolUse additionalContext has WOULD-BLOCK" ctx_has PreToolUse "[WOULD-BLOCK] USO: Simple Bash commands only"
# cat fails when the log is missing; the "none" sentinel then fails contains
check "observe, writable log: WOULD-BLOCK line logged" contains "$(cat "$OBSHOME/.aitools/logs/standing-order-guard.log" 2>/dev/null || echo none)" "[WOULD-BLOCK] USO: Simple Bash commands only"

DIRLOGHOME="$WORK/home-log-is-dir"
mkdir -p "$DIRLOGHOME/.aitools/logs/standing-order-guard.log"  # the log path is a directory
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard --hooks-root "$OBS_ROOT" HOME="$DIRLOGHOME"
check "observe, log path a directory: exit 0" [ "$RC" -eq 0 ]
check "observe, log path a directory: PreToolUse additionalContext preserved" ctx_has PreToolUse "[WOULD-BLOCK] USO: Simple Bash commands only"

run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook standing-order-guard --hooks-root "$OBS_ROOT" HOME="$BADHOME"
check "observe, ~/.aitools a file: exit 0" [ "$RC" -eq 0 ]
check "observe, ~/.aitools a file: PreToolUse additionalContext preserved" ctx_has PreToolUse "[WOULD-BLOCK] USO: Simple Bash commands only"

# Session telemetry (emit_telemetry): a repo whose .scratch/.current-session
# names a session dir. Writable: the event line is appended (proves the path is
# reached). events.jsonl a directory: same decision, stderr only the block message.
SOGREPO="$WORK/sog-repo"
mkdir -p "$SOGREPO/.scratch/session-ok" "$SOGREPO/.scratch/session-bad/events.jsonl"
git -C "$SOGREPO" init -q
printf '%s\n' "$(native_path "$SOGREPO/.scratch/session-ok")" > "$SOGREPO/.scratch/.current-session"
printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"ls"}}' "$(native_path "$SOGREPO")" > "$P"
run_dispatch claude-code PreToolUse "$P" "$SOGREPO" --hook standing-order-guard
check "events.jsonl writable, clean: exit 0, no output" quiet0
# cat fails when the file is missing; the "none" sentinel then fails contains
check "events.jsonl writable: hook_fire event appended" contains "$(cat "$SOGREPO/.scratch/session-ok/events.jsonl" 2>/dev/null || echo none)" '"type":"hook_fire"'

printf '%s\n' "$(native_path "$SOGREPO/.scratch/session-bad")" > "$SOGREPO/.scratch/.current-session"
run_dispatch claude-code PreToolUse "$P" "$SOGREPO" --hook standing-order-guard
check "events.jsonl a directory, clean: exit 0, no output" quiet0

printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"git status && git log"}}' "$(native_path "$SOGREPO")" > "$P"
run_dispatch claude-code PreToolUse "$P" "$SOGREPO" --hook standing-order-guard
check "events.jsonl a directory, &&: exit 2" [ "$RC" -eq 2 ]
check "events.jsonl a directory, &&: stderr is exactly the block message" [ "$ERR" = "USO: Simple Bash commands only --: Don't use '&&' to chain commands. Repair: make separate Bash tool calls instead (for git in another repo, use 'git -C /path' instead of 'cd /path && git'). Retest: re-run each step as its own Bash call." ]

echo "== blocked-subagent-guard =="
printf '{"tool_name":"Agent","tool_input":{"subagent_type":"claude-code-guide","prompt":"x"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook blocked-subagent-guard
check "claude-code-guide: exit 0" [ "$RC" -eq 0 ]
check "claude-code-guide: valid PreToolUse JSON with a reason" ctx_has PreToolUse "DENIED"
check "claude-code-guide: permissionDecision deny" contains "$OUT" '"permissionDecision":"deny"'
check "claude-code-guide: no stderr" [ -z "$ERR" ]

printf '{"tool_name":"Agent","tool_input":{"subagent_type":"Explore","prompt":"x"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook blocked-subagent-guard
check "Explore: exit 0" [ "$RC" -eq 0 ]
check "Explore: valid PreToolUse JSON with a reason" ctx_has PreToolUse "general-purpose"
check "Explore: permissionDecision deny" contains "$OUT" '"permissionDecision":"deny"'
check "Explore: no stderr" [ -z "$ERR" ]

printf '{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"x"}}' > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook blocked-subagent-guard
check "general-purpose: exit 0, no output" quiet0

echo "== command-channel-stop and intelligence-stop =="
PROJ="$WORK/proj"
mkdir -p "$PROJ/.aitools/sessions" "$PROJ/.scratch/session-$PREFIX"
git -C "$PROJ" init -q
# cwd as Claude Code sends it (native path): Python resolves it with os.path,
# which cannot open an MSYS /tmp/... path on Windows.
printf '{"session_id":"%s","cwd":"%s","transcript_path":"","hook_event_name":"Stop","stop_hook_active":false}' "$SID" "$(native_path "$PROJ")" > "$P"
run_dispatch claude-code Stop "$P" "$PROJ" --hook command-channel-stop
check "command-channel, no session DB: exit 0, no output" quiet0
run_dispatch claude-code Stop "$P" "$PROJ" --hook intelligence-stop
check "intelligence, no session DB: exit 0, no output" quiet0

# Clear marker written by no-DB intelligence-stop run before seeding DB observation
rm -f "$PROJ/.scratch/session-$PREFIX/.intelligence-last-check"
"$PYBIN" - "$(native_path "$PROJ/.aitools/sessions/$PREFIX.db")" <<'PYEOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE commander_directives (directive_id INTEGER PRIMARY KEY, directive_type TEXT, priority TEXT, message TEXT, target TEXT, status TEXT, created_at TEXT, acknowledged_at TEXT)")
c.execute("INSERT INTO commander_directives (directive_type, priority, message, target, status, created_at) VALUES ('order', 'flash', 'stop and report', NULL, 'pending', '2026-10-28T00:00:00Z')")
c.execute("CREATE TABLE observations (observation_id INTEGER PRIMARY KEY, category TEXT, text TEXT, created_at TEXT)")
c.execute("INSERT INTO observations (category, text, created_at) VALUES ('OL', 'smoke observation', '2026-10-28T00:00:00Z')")
c.commit()
PYEOF
run_dispatch claude-code Stop "$P" "$PROJ" --hook command-channel-stop
check "command-channel, pending directive: exit 2" [ "$RC" -eq 2 ]
check "command-channel: directive on stderr" contains "$ERR" "[FLASH] ORDER: stop and report"
check "command-channel: no stdout" [ -z "$OUT" ]

run_dispatch claude-code Stop "$P" "$PROJ" --hook command-channel-stop
check "command-channel, acknowledged: exit 0, no output" quiet0

run_dispatch claude-code Stop "$P" "$PROJ" --hook intelligence-stop
check "intelligence, new observation: exit 2" [ "$RC" -eq 2 ]
check "intelligence: [INTEL] header on stderr" contains "$ERR" "[INTEL]"
check "intelligence: observation text on stderr" contains "$ERR" "smoke observation"
check "intelligence: no stdout" [ -z "$OUT" ]

run_dispatch claude-code Stop "$P" "$PROJ" --hook intelligence-stop
check "intelligence, marker advanced: exit 0, no output" quiet0

echo "== harness-db-sessionend =="
printf '{"session_id":"%s","cwd":"%s","hook_event_name":"SessionEnd","reason":"other"}' "$SID" "$(native_path "$NOGIT")" > "$P"
run_dispatch claude-code SessionEnd "$P" "$NOGIT" --hook harness-db-sessionend
check "no helper: exit 0, no output" quiet0

mkdir -p "$TEST_HOME/.aitools/bin"
HDB_CALLS="$WORK/hdb-calls.txt"
# Fake helper: records subcommands to FAKE_CALLS_FILE and exits 1 for subcommands in FAKE_FAIL
cat > "$TEST_HOME/.aitools/bin/harness-db.py" <<'PYEOF'
import os, sys
cmd = sys.argv[1] if len(sys.argv) > 1 else ""
calls_file = os.environ.get("FAKE_CALLS_FILE", "")
if calls_file:
    with open(calls_file, "a", encoding="utf-8") as fh:
        fh.write(cmd + "\n")
if cmd in os.environ.get("FAKE_FAIL", "").split(","):
    sys.stderr.write("helper failed: " + cmd + "\n")
    sys.exit(1)
print("ok: " + cmd)
PYEOF
SE_LOG="$TEST_HOME/.aitools/logs/harness-db-sessionend.log"
: > "$HDB_CALLS"
run_dispatch claude-code SessionEnd "$P" "$NOGIT" --hook harness-db-sessionend FAKE_FAIL= FAKE_CALLS_FILE="$(native_path "$HDB_CALLS")"
check "all steps ok: exit 0, no output" quiet0
check "all steps ok: invoked session, process-events, ship, export" eval 'contains "$(cat "$HDB_CALLS")" "session" && contains "$(cat "$HDB_CALLS")" "process-events" && contains "$(cat "$HDB_CALLS")" "ship" && contains "$(cat "$HDB_CALLS")" "export"'
check "all steps ok: no hook log line" [ ! -f "$SE_LOG" ]

run_dispatch claude-code SessionEnd "$P" "$NOGIT" --hook harness-db-sessionend FAKE_FAIL=session,export FAKE_CALLS_FILE="$(native_path "$HDB_CALLS")"
check "two steps fail: exit 0, no output (never blocks session end)" quiet0
# cat fails when the log is missing; the "none" sentinel then fails contains
check "two steps fail: hook log line records failed steps" contains "$(cat "$SE_LOG" 2>/dev/null || echo none)" "[harness-db-sessionend] [info] session $SID: harness-db.py session end, export failed"
rm -f "$TEST_HOME/.aitools/bin/harness-db.py"

echo "== tool-ops-session-audit =="
mkdir -p "$TEST_HOME/.aitools/registries"
cp "$REPO/registries/tool-ops.json" "$TEST_HOME/.aitools/registries/tool-ops.json"
printf '{"session_id":"%s","hook_event_name":"SessionEnd"}' "$SID" > "$P"
# D-DEL17: the delegation-duty-guard probes expect the alias pin the model policy checks
run_dispatch claude-code SessionEnd "$P" "$NOGIT" --hook tool-ops-session-audit ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5
check "exit 0, no output" quiet0
AUDIT_LOG="$TEST_HOME/.aitools/logs/tool-ops-audit.jsonl"
check "audit log file written" [ -f "$AUDIT_LOG" ]
check "audit line logged with passes > 0 and 0 failures/skips/drift" grep -qE '"test_pass":[1-9][0-9]*,"test_fail":0,"test_skip":0,"drift_count":0' "$AUDIT_LOG"

echo "== SessionEnd/SessionStart hooks without ait-harvest.py =="
for pair in "session-archive:SessionEnd" "harvest-session:SessionEnd" "session-catchup:SessionStart"; do
    hid="${pair%%:*}"
    ev="${pair#*:}"
    printf '{"session_id":"%s","cwd":"%s","hook_event_name":"%s"}' "$SID" "$(native_path "$NOGIT")" "$ev" > "$P"
    run_dispatch claude-code "$ev" "$P" "$NOGIT" --hook "$hid"
    check "$hid: exit 0, no output" quiet0
    log="$TEST_HOME/.aitools/logs/${hid}.log"
    # cat fails when the log is missing; the "none" sentinel then fails contains
    check "$hid: fallback log line" contains "$(cat "$log" 2>/dev/null || echo none)" "[$hid] [info] ${hid}: ait-harvest.py not found in installed bin_root"
done

echo "== hook-test-lib self-test: no JSON parser counts as skip, never ok =="
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"x"}}' > "$WORK/out.txt"
OUT="$(cat "$WORK/out.txt")"
_pass=$PASS
_skip=$SKIP
export HOOK_TEST_NO_JSON=1
check "ctx_is without a parser (expected: skip)" ctx_is PreToolUse "x"
check "ctx_has without a parser (expected: skip)" ctx_has PreToolUse "x"
unset HOOK_TEST_NO_JSON
_skipped=$((SKIP - _skip))
_passed=$((PASS - _pass))
SKIP=$_skip  # the two simulated skips are the subject of this test, not real skips
check "the two checks were skipped, not passed" [ "$_skipped" -eq 2 ]
check "no pass was counted for them" [ "$_passed" -eq 0 ]

finish_tests "test-hooks-smoke"
