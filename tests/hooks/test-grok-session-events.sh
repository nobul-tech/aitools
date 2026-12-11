#!/usr/bin/env bash
# test-grok-session-events.sh -- the Grok Build session-event filters of the
# aitools SessionEnd and Stop hooks, and the telemetry of
# tool-ops-session-audit.sh's contract tests.
#
# Intent: prove that the SessionEnd hooks skip a Grok Build subagent's own
# SessionEnd (payload key "subagentType"), that the Stop hooks skip Grok
# Build's session-end Stop ("reason" other than "end_turn"), that Claude Code
# payloads and "end_turn" still reach each hook's normal path, and that
# tool-ops-session-audit.sh writes no hook_block event. NOT the hooks' other
# logic (test-hooks-smoke.sh). Consumed by: CI (all three jobs), anyone
# changing these hooks.
#
# Every hook runs with HOME = an isolated home under $WORK (lib TEST_HOME),
# AITOOLS_REPO_PATH = a fixture with registries/tool-ops.json, and cwd = a
# fixture git repo whose .scratch/.current-session names a fixture session
# dir; payload cwd is that repo. No hook can reach the real HOME, repo or
# dotprofile: ait-harvest.py is never found (no copy in the fixture repo, the
# isolated HOME or $HOME/repos/aitools), and harness-db-sessionend.sh finds
# only a fake harness-db.py in the isolated ~/.aitools/bin.
#
# Cases:
#  1. SessionEnd hooks, Grok Build subagent payload (the measured shape):
#     exit 0, no stdout, no stderr, nothing under $WORK added or changed
#     (every path with size and md5, before and after the run).
#     The same hooks with a Claude Code payload and a Grok Build main-session
#     payload reach the normal path. Proof per hook:
#       session-archive.sh, harvest-session.sh: their fallback log line
#         (ait-harvest.py not found, or no Python)
#       tool-ops-session-audit.sh: its audit line
#       harness-db-sessionend.sh: the fake harness-db.py records its calls
#         (python with sqlite3 needed; else skipped)
#  2. Stop hooks, "reason":"shutdown" and "reason":"channel_closed": exit 0,
#     no output, nothing under $WORK added or changed. The fixture holds a
#     pending commander directive (command-channel-stop would acknowledge it)
#     and a session dir (intelligence-stop would write its marker there).
#  3. Stop hooks, a Claude Code payload (no "reason"; one variant quoting
#     "reason":"shutdown" inside last_assistant_message) and a Grok Build
#     "end_turn" payload (its lastAssistantMessage quotes "reason":"shutdown"
#     too) reach the normal path. Proof per hook:
#       command-channel-stop.sh: exit 2 and the pending directive on stderr
#         (python with sqlite3; else skipped)
#       intelligence-stop.sh: .intelligence-last-check written in the fixture
#         session dir (python with sqlite3; else skipped)
#       failure-mode-*-stop.sh (stubs: exit 0, no output on every path): the
#         real stub is quiet on every payload; a temp copy that prints a
#         marker before its final exit 0 prints it for these payloads and
#         not for the shutdown payload
#  4. tool-ops-session-audit.sh, main-session payload, with a fixture
#     ~/.claude/hooks/block-claude-code-guide.sh: the audit line has 2 passes,
#     0 failures, and the fixture session's events.jsonl has no hook_block.
#
# TEST_HOOKS_DIR=<dir> runs the cases against another copy of the hooks
# (default shared/hooks), e.g. the hooks before the filters, to see the cases
# fail there.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-grok-session-events.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-grok-session-events.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

HD="${TEST_HOOKS_DIR:-$HOOKS}"

SID="5e55a0ee-1111-2222-3333-444455556666"   # main session
CID="c41dc41d-aaaa-bbbb-cccc-ddddeeeeffff"   # Grok Build subagent
PREFIX="5e55a0ee-1"                           # first 10 characters of SID

# --- Fixtures -----------------------------------------------------------------
SNAP="$WORK/snap"            # payloads and listings; not part of the listing
FXREPO="$WORK/fx/repo"
SESS="$FXREPO/.scratch/session-$SID"
FXAIT="$WORK/fx/aitools"
mkdir -p "$SNAP" "$SESS" "$FXREPO/.aitools/sessions" "$FXAIT/registries" \
    "$TEST_HOME/.claude/hooks" "$TEST_HOME/.aitools/bin"
git init -q "$FXREPO"
printf '%s\n' "$(native_path "$SESS")" > "$FXREPO/.scratch/.current-session"
printf '{}\n' > "$FXAIT/registries/tool-ops.json"
cp "$HD/block-claude-code-guide.sh" "$TEST_HOME/.claude/hooks/"
# Fake harness-db.py: records each call beside itself, prints like the real one
cat > "$TEST_HOME/.aitools/bin/harness-db.py" <<'PYEOF'
import os, sys
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "calls.txt"), "a") as f:
    f.write(" ".join(sys.argv[1:]) + "\n")
print("ok: " + (sys.argv[1] if len(sys.argv) > 1 else ""))
PYEOF
HDB_CALLS="$TEST_HOME/.aitools/bin/calls.txt"
DB="$FXREPO/.aitools/sessions/$PREFIX.db"
MARKER="$SESS/.intelligence-last-check"
EVENTS="$SESS/events.jsonl"
AUDIT_LOG="$TEST_HOME/.claude/hooks/logs/tool-ops-audit.jsonl"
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
# runner's own files (out.txt, err.txt, ctx.txt, snap/)
listing() {
    perl -MFile::Find -MDigest::MD5 -e '
        my $root = shift;
        my @l;
        find({ no_chdir => 1, wanted => sub {
            my $p = $File::Find::name;
            (my $r = $p) =~ s{^\Q$root\E}{};
            return if $r =~ m{^/(?:out\.txt|err\.txt|ctx\.txt|snap)(?:/|$)};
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

# run_quiet <hook> <payload>: run with a listing before and after; sets
# SAME=1 when nothing under $WORK was added or changed
SAME=0
run_quiet() {
    listing "$SNAP/before.txt"
    run_hook "$1" "$2" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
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
# Grok Build SessionEnd with explicit null / empty subagentType (must NOT skip)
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

if [ -n "$PYBIN" ]; then
    seed_directive
fi

# --- 1. SessionEnd hooks --------------------------------------------------------
echo "== 1. SessionEnd hooks, Grok Build subagent payload: nothing happens =="
for h in session-archive.sh harvest-session.sh tool-ops-session-audit.sh harness-db-sessionend.sh; do
    run_quiet "$HD/$h" "$P_SE_CHILD"
    check "$h, subagent: exit 0, no output" quiet0
    check "$h, subagent: nothing written under \$WORK" nothing_written
done

echo "== 1. SessionEnd hooks, Claude Code and Grok Build main payloads: normal path =="
for p in "$P_SE_CC" "$P_SE_GROK" "$P_SE_NULL" "$P_SE_EMPTY"; do
    case "$p" in
        *se-cc.json) lbl="claude" ;;
        *se-null.json) lbl="grok subagentType=null" ;;
        *se-empty.json) lbl="grok subagentType=empty" ;;
        *) lbl="grok main" ;;
    esac
    for h in session-archive.sh harvest-session.sh; do
        log="$TEST_HOME/.aitools/logs/${h%.sh}.log"
        rm -f "$log"
        run_hook "$HD/$h" "$p" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
        check "$h, $lbl: exit 0, no output" quiet0
        check "$h, $lbl: fallback log line (normal path reached)" file_has "[${h%.sh}] [warn]" "$log"
    done
    rm -f "$AUDIT_LOG"
    run_hook "$HD/tool-ops-session-audit.sh" "$p" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
    check "tool-ops-session-audit.sh, $lbl: exit 0, no output" quiet0
    check "tool-ops-session-audit.sh, $lbl: audit line for the session" file_has "\"session_id\":\"$SID\"" "$AUDIT_LOG"
    if [ -n "$PYBIN" ]; then
        rm -f "$HDB_CALLS"
        run_hook "$HD/harness-db-sessionend.sh" "$p" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
        check "harness-db-sessionend.sh, $lbl: exit 0" [ "$RC" -eq 0 ]
        check "harness-db-sessionend.sh, $lbl: helper called (session end)" file_has "session end --id $SID" "$HDB_CALLS"
        check "harness-db-sessionend.sh, $lbl: status line" contains "$OUT" "Harness DB: session $SID ended"
    else
        skip "harness-db-sessionend.sh, $lbl: normal path (no python with sqlite3)"
    fi
done

# --- 2. Stop hooks, session-end Stop --------------------------------------------
echo "== 2. Stop hooks, Grok Build session-end Stop: nothing happens =="
rm -f "$MARKER" "$EVENTS"
for p in "$P_STOP_SHUT" "$P_STOP_CLOSED"; do
    case "$p" in *shutdown.json) lbl="shutdown" ;; *) lbl="channel_closed" ;; esac
    for h in command-channel-stop.sh intelligence-stop.sh failure-mode-identity-stop.sh failure-mode-verify-stop.sh; do
        run_quiet "$HD/$h" "$p"
        check "$h, $lbl: exit 0, no output" quiet0
        check "$h, $lbl: nothing written under \$WORK" nothing_written
    done
done
if [ -n "$PYBIN" ]; then
    check "command-channel-stop.sh: the directive is still pending" [ "$(pending_count)" = "1" ]
else
    skip "command-channel-stop.sh: pending directive (no python with sqlite3)"
fi

# --- 3. Stop hooks, Claude Code Stop and end_turn: normal path -----------------
echo "== 3. Stop hooks, Claude Code Stop and Grok Build end_turn: normal path =="
for p in "$P_STOP_CC" "$P_STOP_CC_Q" "$P_STOP_END"; do
    case "$p" in
        *stop-cc.json) lbl="claude" ;;
        *stop-cc-quoted.json) lbl="claude, quoted reason" ;;
        *) lbl="end_turn" ;;
    esac
    if [ -n "$PYBIN" ]; then
        seed_directive
        run_hook "$HD/command-channel-stop.sh" "$p" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
        check "command-channel-stop.sh, $lbl: exit 2" [ "$RC" -eq 2 ]
        check "command-channel-stop.sh, $lbl: directive on stderr" contains "$ERR" "[FLASH] ORDER: grok session test directive"
        rm -f "$MARKER"
        run_hook "$HD/intelligence-stop.sh" "$p" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
        check "intelligence-stop.sh, $lbl: exit 0, no output" quiet0
        check "intelligence-stop.sh, $lbl: marker written in the session dir" [ -f "$MARKER" ]
    else
        skip "command-channel-stop.sh and intelligence-stop.sh, $lbl: normal path (no python with sqlite3)"
    fi
done
for h in failure-mode-identity-stop.sh failure-mode-verify-stop.sh; do
    INSTR="$WORK/instr-$h"
    PERLIO=:perlio perl -0pe 's/\nexit 0\n\z/\nprintf "stub-normal-path\\n"\nexit 0\n/' "$HD/$h" > "$INSTR"
    check "$h: instrumented copy has the marker before its final exit 0" file_has 'printf "stub-normal-path\n"' "$INSTR"
    for p in "$P_STOP_CC" "$P_STOP_CC_Q" "$P_STOP_END"; do
        run_hook "$HD/$h" "$p" "$FXREPO"
        check "$h, $(basename "$p" .json): exit 0, no output" quiet0
        run_hook "$INSTR" "$p" "$FXREPO"
        check "$h copy, $(basename "$p" .json): normal path reached" [ "$OUT" = "stub-normal-path" ]
    done
    run_hook "$INSTR" "$P_STOP_SHUT" "$FXREPO"
    check "$h copy, shutdown: normal path not reached" quiet0
done

# --- 4. tool-ops-session-audit.sh contract tests: no hook_block event ----------
echo "== 4. tool-ops-session-audit.sh: contract tests write no hook_block =="
rm -f "$AUDIT_LOG" "$EVENTS"
run_hook "$HD/tool-ops-session-audit.sh" "$P_SE_GROK" "$FXREPO" AITOOLS_REPO_PATH="$FXAIT"
check "main payload: exit 0, no output" quiet0
check "main payload: audit line with 2 passes, 0 failures" file_has '"test_pass":2,"test_fail":0' "$AUDIT_LOG"
check "main payload: no hook_block in the session's events.jsonl" no_hook_block
# The fixture really logs a block when the guard runs in the repo (the check above can fail)
printf '{"tool_name":"Agent","tool_input":{"subagent_type":"claude-code-guide"}}' > "$SNAP/bccg.json"
run_hook "$TEST_HOME/.claude/hooks/block-claude-code-guide.sh" "$SNAP/bccg.json" "$FXREPO"
check "control: the guard run in the fixture repo logs a hook_block" file_has '"type":"hook_block"' "$EVENTS"

finish_tests "test-grok-session-events"
