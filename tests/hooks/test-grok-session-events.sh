#!/usr/bin/env bash
# test-grok-session-events.sh -- end-to-end tests for the Grok Build
# session-event filters of the aitools SessionEnd and Stop hooks via
# shared/hooks/dispatch.py, and the clean-CWD telemetry isolation of
# tool-ops-session-audit's contract tests.
#
# Intent: prove that the SessionEnd hooks skip a Grok Build subagent's own
# SessionEnd (payload key "subagentType"), that explicit null/empty
# "subagentType" stays main-session (PR #205 B-5), that the Stop hooks skip
# Grok Build's session-end Stop ("reason" other than "end_turn"), that Claude
# Code payloads and "end_turn" still reach each hook's normal path, and that
# tool-ops-session-audit writes no hook_block event into the repo's session
# telemetry. Retired per Q-HAK-1: failure-mode-identity-stop and
# failure-mode-verify-stop stubs are no longer invoked. NOT the hooks' other
# logic (test-hooks-smoke.sh). Consumed by: CI (all three jobs), anyone
# changing these hooks.
#
# Every hook runs via shared/hooks/dispatch.py with HOME = an isolated home
# under $WORK (lib TEST_HOME), a deployed fixture
# $TEST_HOME/.aitools/registries/tool-ops.json, and cwd = a fixture git repo
# whose .scratch/.current-session names a fixture session dir; payload cwd is
# that repo. No hook can reach the real HOME, repo or dotprofile:
# ait-harvest.py is never found in $TEST_HOME/.aitools/bin (#196), and
# harness-db-sessionend finds only a fake harness-db.py in $TEST_HOME/.aitools/bin.
#
# Cases:
#  1. SessionEnd hooks, Grok Build subagent payload (the measured shape):
#     exit 0, no stdout, no stderr, nothing under $WORK added or changed
#     (every path with size and md5, before and after the run).
#     The same hooks with a Claude Code payload, a Grok Build main-session
#     payload, and explicit subagentType=null / subagentType="" payloads reach
#     the normal path. Proof per hook:
#       session-archive, harvest-session: their fallback log line
#         (ait-harvest.py not found in installed bin_root)
#       tool-ops-session-audit: its audit line in ~/.aitools/logs/tool-ops-audit.jsonl (O4)
#       harness-db-sessionend: the fake harness-db.py records its calls
#         (session end, process-events, ship, export) with empty stdout/stderr
#  2. Stop hooks (command-channel-stop, intelligence-stop), "reason":"shutdown"
#     and "reason":"channel_closed": exit 0, no output, nothing under $WORK
#     added or changed. The fixture holds a pending commander directive
#     (command-channel-stop would acknowledge it) and a session dir
#     (intelligence-stop would write its marker there).
#  3. Stop hooks, a Claude Code payload (no "reason"; one variant quoting
#     "reason":"shutdown" inside last_assistant_message) and a Grok Build
#     "end_turn" payload (its lastAssistantMessage quotes "reason":"shutdown"
#     too) reach the normal path. Proof per hook:
#       command-channel-stop: exit 2 and the pending directive on stderr
#       intelligence-stop: .intelligence-last-check written in the fixture
#         session dir
#  4. tool-ops-session-audit, main-session payload, with deployed tool-ops.json
#     mock-json-pipe contract probes targeting blocked-subagent-guard via
#     dispatch.py: the audit line has 2 passes, 0 failures, 0 skips, 0 drift,
#     and the fixture session's events.jsonl has no hook_block (while running
#     blocked-subagent-guard directly in the fixture repo DOES log hook_block).
#
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-grok-session-events.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-grok-session-events.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-grok-session-events: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

SID="5e55a0ee-1111-2222-3333-444455556666"   # main session
CID="c41dc41d-aaaa-bbbb-cccc-ddddeeeeffff"   # Grok Build subagent
PREFIX="5e55a0ee-1"                           # first 10 characters of SID

# --- Fixtures -----------------------------------------------------------------
SNAP="$WORK/snap"            # payloads and listings; not part of the listing
FXREPO="$WORK/fx/repo"
SESS="$FXREPO/.scratch/session-$SID"
mkdir -p "$SNAP" "$SESS" "$FXREPO/.aitools/sessions" \
    "$TEST_HOME/.aitools/registries" "$TEST_HOME/.aitools/bin" "$TEST_HOME/.aitools/logs"
git init -q "$FXREPO"
printf '%s\n' "$(native_path "$SESS")" > "$FXREPO/.scratch/.current-session"

# Deployed fixture tool-ops.json under isolated TEST_HOME (~/.aitools/registries/):
# grok-tui runs 2 mock-json-pipe contract probes against blocked-subagent-guard
# via dispatch.py from a clean non-git CWD; claude-code runs empty verifications.
cat > "$TEST_HOME/.aitools/registries/tool-ops.json" <<'JSONEOF'
{
  "tools": {
    "claude-code": {
      "verifications": []
    },
    "grok-tui": {
      "verifications": [
        {
          "name": "blocked-subagent-guard contract",
          "type": "mock-json-pipe",
          "harness": "claude-code",
          "hook": "blocked-subagent-guard",
          "event": "PreToolUse",
          "cases": [
            {
              "name": "denies claude-code-guide",
              "input": {
                "tool_name": "Agent",
                "tool_input": {
                  "subagent_type": "claude-code-guide",
                  "prompt": "check hooks"
                }
              },
              "expectExit": 0,
              "expectStdout": "\"permissionDecision\":\"deny\""
            },
            {
              "name": "allows general-purpose",
              "input": {
                "tool_name": "Agent",
                "tool_input": {
                  "subagent_type": "general-purpose",
                  "prompt": "research"
                }
              },
              "expectExit": 0,
              "expectStdout": null,
              "expectStderr": null
            }
          ]
        }
      ]
    }
  }
}
JSONEOF

# Fake harness-db.py: records each call beside itself, prints like the real one
cat > "$TEST_HOME/.aitools/bin/harness-db.py" <<'PYEOF'
import os, sys
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "calls.txt"), "a", encoding="utf-8") as f:
    f.write(" ".join(sys.argv[1:]) + "\n")
print("ok: " + (sys.argv[1] if len(sys.argv) > 1 else ""))
PYEOF
HDB_CALLS="$TEST_HOME/.aitools/bin/calls.txt"
DB="$FXREPO/.aitools/sessions/$PREFIX.db"
MARKER="$SESS/.intelligence-last-check"
EVENTS="$SESS/events.jsonl"
AUDIT_LOG="$TEST_HOME/.aitools/logs/tool-ops-audit.jsonl"
NREPO="$(native_path "$FXREPO")"

# seed_directive: one pending commander directive in the fixture session DB
# (any earlier rows removed)
seed_directive() {
    "$PYBIN" - "$(native_path "$DB")" <<'PYEOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE IF NOT EXISTS commander_directives (directive_id INTEGER PRIMARY KEY, directive_type TEXT, priority TEXT, message TEXT, target TEXT, status TEXT, created_at TEXT, acknowledged_at TEXT)")
c.execute("DELETE FROM commander_directives")
c.execute("INSERT INTO commander_directives (directive_type, priority, message, target, status, created_at) VALUES ('order', 'flash', 'grok session test directive', NULL, 'pending', '2026-12-10T00:00:00Z')")
c.commit()
c.close()
PYEOF
}

# pending_count: number of pending directives in the fixture session DB
pending_count() {
    "$PYBIN" - "$(native_path "$DB")" <<'PYEOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
print(c.execute("SELECT COUNT(*) FROM commander_directives WHERE status = 'pending'").fetchone()[0])
c.close()
PYEOF
}

# listing <file>: every path under $WORK with its size and md5, except the
# runner's own files (out.txt, err.txt, ctx.txt, snap/) and dispatch.py's
# centralized RFC-0017 compliance log (hook-compliance.jsonl).
listing() {
    perl -MFile::Find -MDigest::MD5 -e '
        my $root = shift;
        my @l;
        find({ no_chdir => 1, wanted => sub {
            my $p = $File::Find::name;
            (my $r = $p) =~ s{^\Q$root\E}{};
            return if $r =~ m{^/(?:out\.txt|err\.txt|ctx\.txt|snap)(?:/|$)};
            return if $r eq "/home/.aitools/logs/hook-compliance.jsonl";
            if (-f $p) {
                open(my $fh, "<", $p) or die "cannot read $p: $!\n";
                binmode $fh;
                push @l, sprintf("%s %d %s", $r, -s $p, Digest::MD5->new->addfile($fh)->hexdigest);
                close $fh;
            } else {
                push @l, "$r/";
            }
        } }, $root);
        print "$_\n" for sort @l;
    ' "$WORK" > "$1"
}

# run_quiet <harness> <event> <hook_id> <payload>: run with a listing before
# and after; sets SAME=1 when nothing under $WORK was added or changed
SAME=0
run_quiet() {
    local harness="$1" ev="$2" hid="$3" payload="$4"
    listing "$SNAP/before.txt"
    run_dispatch "$harness" "$ev" "$payload" "$FXREPO" --hook "$hid"
    listing "$SNAP/after.txt"
    SAME=0
    if cmp -s "$SNAP/before.txt" "$SNAP/after.txt"; then
        SAME=1
    else
        printf '       changed under $WORK:\n'
        diff "$SNAP/before.txt" "$SNAP/after.txt" | sed -n '1,10p' || true  # diff exits 1 on a difference; shown only
    fi
}
nothing_written() { [ "$SAME" -eq 1 ]; }
file_has() { grep -F -- "$1" "$2" >/dev/null 2>&1; }  # file_has <text> <file>; missing file = no
no_hook_block() { ! file_has '"type":"hook_block"' "$EVENTS"; }

# --- Payloads -----------------------------------------------------------------
# Grok Build SessionEnd of a subagent (b2eb-1-gbprobe section (e), measured)
P_SE_CHILD="$SNAP/se-child.json"
printf '{"hookEventName":"session_end","hook_event_name":"SessionEnd","sessionId":"%s","session_id":"%s","cwd":"%s","workspaceRoot":"%s","timestamp":"2026-12-10T17:54:55.188911+00:00","transcriptPath":"%s/t/%s.jsonl","permissionMode":"bypassPermissions","reason":"shutdown","subagentType":"general-purpose","transcript_path":"%s/t/%s.jsonl","permission_mode":"bypassPermissions"}' \
    "$CID" "$CID" "$NREPO" "$NREPO" "$NREPO" "$CID" "$NREPO" "$CID" > "$P_SE_CHILD"
# Grok Build SessionEnd of the main session: same keys, no subagentType
P_SE_GROK="$SNAP/se-grok.json"
printf '{"hookEventName":"session_end","hook_event_name":"SessionEnd","sessionId":"%s","session_id":"%s","cwd":"%s","workspaceRoot":"%s","timestamp":"2026-12-10T17:55:01.000000+00:00","transcriptPath":"%s/t/%s.jsonl","permissionMode":"bypassPermissions","reason":"shutdown","transcript_path":"%s/t/%s.jsonl","permission_mode":"bypassPermissions"}' \
    "$SID" "$SID" "$NREPO" "$NREPO" "$NREPO" "$SID" "$NREPO" "$SID" > "$P_SE_GROK"
# Claude Code SessionEnd
P_SE_CC="$SNAP/se-cc.json"
printf '{"session_id":"%s","transcript_path":"%s/t/%s.jsonl","cwd":"%s","hook_event_name":"SessionEnd","reason":"other"}' \
    "$SID" "$NREPO" "$SID" "$NREPO" > "$P_SE_CC"
# Grok Build session-end Stop (measured keys) and the channel_closed variant
P_STOP_SHUT="$SNAP/stop-shutdown.json"
printf '{"cwd":"%s","hookEventName":"stop","hook_event_name":"Stop","permissionMode":"bypassPermissions","permission_mode":"bypassPermissions","reason":"shutdown","sessionId":"%s","session_id":"%s","stopHookActive":false,"stop_hook_active":false,"timestamp":"2026-12-10T17:55:00.000000+00:00","transcriptPath":"","transcript_path":"","workspaceRoot":"%s"}' \
    "$NREPO" "$SID" "$SID" "$NREPO" > "$P_STOP_SHUT"
P_STOP_CLOSED="$SNAP/stop-closed.json"
PERLIO=:perlio perl -pe 's/"reason":"shutdown"/"reason":"channel_closed"/' "$P_STOP_SHUT" > "$P_STOP_CLOSED"
# Grok Build SessionEnd with explicit null / empty subagentType (must NOT skip; B-5)
P_SE_NULL="$SNAP/se-null.json"
printf '{"hookEventName":"session_end","hook_event_name":"SessionEnd","sessionId":"%s","session_id":"%s","cwd":"%s","reason":"shutdown","subagentType":null}' \
    "$SID" "$SID" "$NREPO" > "$P_SE_NULL"
P_SE_EMPTY="$SNAP/se-empty.json"
printf '{"hookEventName":"session_end","hook_event_name":"SessionEnd","sessionId":"%s","session_id":"%s","cwd":"%s","reason":"shutdown","subagentType":""}' \
    "$SID" "$SID" "$NREPO" > "$P_SE_EMPTY"
# Grok Build turn-end Stop (measured keys); the last message quotes a shutdown reason
P_STOP_END="$SNAP/stop-end-turn.json"
printf '{"backgroundTasks":[],"cwd":"%s","hookEventName":"stop","hook_event_name":"Stop","lastAssistantMessage":"payload was {\\"reason\\":\\"shutdown\\"}","last_assistant_message":"payload was {\\"reason\\":\\"shutdown\\"}","permissionMode":"bypassPermissions","permission_mode":"bypassPermissions","promptId":"p1","reason":"end_turn","sessionCrons":[],"sessionId":"%s","session_id":"%s","stopHookActive":false,"stop_hook_active":false,"timestamp":"2026-12-10T17:54:50.000000+00:00","transcriptPath":"","transcript_path":"","workspaceRoot":"%s"}' \
    "$NREPO" "$SID" "$SID" "$NREPO" > "$P_STOP_END"
# Claude Code Stop: no reason; the second quotes a shutdown reason in its last message
P_STOP_CC="$SNAP/stop-cc.json"
printf '{"session_id":"%s","transcript_path":"","cwd":"%s","permission_mode":"default","hook_event_name":"Stop","stop_hook_active":false}' \
    "$SID" "$NREPO" > "$P_STOP_CC"
P_STOP_CC_Q="$SNAP/stop-cc-quoted.json"
printf '{"session_id":"%s","transcript_path":"","cwd":"%s","permission_mode":"default","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"the hook saw \\"reason\\": \\"shutdown\\""}' \
    "$SID" "$NREPO" > "$P_STOP_CC_Q"

seed_directive

# --- 1. SessionEnd hooks --------------------------------------------------------
echo "== 1. SessionEnd hooks, Grok Build subagent payload: nothing happens =="
for hid in session-archive harvest-session tool-ops-session-audit harness-db-sessionend; do
    run_quiet grok-tui SessionEnd "$hid" "$P_SE_CHILD"
    check "$hid, subagent: exit 0, no output" quiet0
    check "$hid, subagent: nothing written under \$WORK" nothing_written
done

echo "== 1. SessionEnd hooks, Claude Code and Grok Build main payloads: normal path =="
for p in "$P_SE_CC" "$P_SE_GROK" "$P_SE_NULL" "$P_SE_EMPTY"; do
    case "$p" in
        *se-cc.json) lbl="claude"; harness="claude-code" ;;
        *se-null.json) lbl="grok subagentType=null"; harness="grok-tui" ;;
        *se-empty.json) lbl="grok subagentType=empty"; harness="grok-tui" ;;
        *) lbl="grok main"; harness="grok-tui" ;;
    esac
    for hid in session-archive harvest-session; do
        log="$TEST_HOME/.aitools/logs/${hid}.log"
        rm -f "$log"
        run_dispatch "$harness" SessionEnd "$p" "$FXREPO" --hook "$hid"
        check "$hid, $lbl: exit 0, no output" quiet0
        check "$hid, $lbl: fallback log line (normal path reached)" file_has "[$hid] [info] $hid: ait-harvest.py not found in installed bin_root" "$log"
    done
    rm -f "$AUDIT_LOG"
    run_dispatch "$harness" SessionEnd "$p" "$FXREPO" --hook tool-ops-session-audit
    check "tool-ops-session-audit, $lbl: exit 0, no output" quiet0
    check "tool-ops-session-audit, $lbl: audit line for the session" file_has "\"session_id\":\"$SID\"" "$AUDIT_LOG"
    rm -f "$HDB_CALLS"
    run_dispatch "$harness" SessionEnd "$p" "$FXREPO" --hook harness-db-sessionend
    check "harness-db-sessionend, $lbl: exit 0, no output" quiet0
    check "harness-db-sessionend, $lbl: helper called (session end)" file_has "session end --id $SID" "$HDB_CALLS"
    check "harness-db-sessionend, $lbl: helper called (process-events)" file_has "process-events --session $SID" "$HDB_CALLS"
    check "harness-db-sessionend, $lbl: helper called (ship)" file_has "ship" "$HDB_CALLS"
    check "harness-db-sessionend, $lbl: helper called (export)" file_has "export --format json --session $SID" "$HDB_CALLS"
done

# --- 2. Stop hooks, session-end Stop --------------------------------------------
echo "== 2. Stop hooks, Grok Build session-end Stop: nothing happens =="
rm -f "$MARKER" "$EVENTS"
for p in "$P_STOP_SHUT" "$P_STOP_CLOSED"; do
    case "$p" in *shutdown.json) lbl="shutdown" ;; *) lbl="channel_closed" ;; esac
    for hid in command-channel-stop intelligence-stop; do
        run_quiet grok-tui Stop "$hid" "$p"
        check "$hid, $lbl: exit 0, no output" quiet0
        check "$hid, $lbl: nothing written under \$WORK" nothing_written
    done
done
check "command-channel-stop: the directive is still pending" [ "$(pending_count)" = "1" ]

# --- 3. Stop hooks, Claude Code Stop and end_turn: normal path -----------------
echo "== 3. Stop hooks, Claude Code Stop and Grok Build end_turn: normal path =="
for p in "$P_STOP_CC" "$P_STOP_CC_Q" "$P_STOP_END"; do
    case "$p" in
        *stop-cc.json) lbl="claude"; harness="claude-code" ;;
        *stop-cc-quoted.json) lbl="claude, quoted reason"; harness="claude-code" ;;
        *) lbl="end_turn"; harness="grok-tui" ;;
    esac
    seed_directive
    run_dispatch "$harness" Stop "$p" "$FXREPO" --hook command-channel-stop
    check "command-channel-stop, $lbl: exit 2" [ "$RC" -eq 2 ]
    check "command-channel-stop, $lbl: directive on stderr" contains "$ERR" "[FLASH] ORDER: grok session test directive"
    check "command-channel-stop, $lbl: no stdout" [ -z "$OUT" ]
    rm -f "$MARKER"
    run_dispatch "$harness" Stop "$p" "$FXREPO" --hook intelligence-stop
    check "intelligence-stop, $lbl: exit 0, no output" quiet0
    check "intelligence-stop, $lbl: marker written in the session dir" [ -f "$MARKER" ]
done

# --- 4. tool-ops-session-audit contract tests: no hook_block event -------------
echo "== 4. tool-ops-session-audit: contract tests write no hook_block =="
rm -f "$AUDIT_LOG" "$EVENTS"
run_dispatch grok-tui SessionEnd "$P_SE_GROK" "$FXREPO" --hook tool-ops-session-audit
check "main payload: exit 0, no output" quiet0
check "main payload: audit line with 2 passes, 0 failures, 0 skips, 0 drift" file_has '"test_pass":2,"test_fail":0,"test_skip":0,"drift_count":0' "$AUDIT_LOG"
check "main payload: no hook_block in the session's events.jsonl" no_hook_block
# Control: the fixture really logs a hook_block when blocked-subagent-guard runs in the repo
printf '{"session_id":"%s","cwd":"%s","tool_name":"Agent","tool_input":{"subagent_type":"claude-code-guide","prompt":"x"}}' "$SID" "$NREPO" > "$SNAP/bccg.json"
run_dispatch claude-code PreToolUse "$SNAP/bccg.json" "$FXREPO" --hook blocked-subagent-guard
check "control: blocked-subagent-guard run in the fixture repo logs a hook_block" file_has '"type":"hook_block"' "$EVENTS"

finish_tests "test-grok-session-events"
