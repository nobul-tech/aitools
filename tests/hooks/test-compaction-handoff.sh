#!/usr/bin/env bash
# test-compaction-handoff.sh -- tests for shared/hooks/compaction-handoff.sh
# (Stop, PreCompact, PostCompact, SessionStart matcher "compact", PostToolUse;
# saves the last reply and delivers the post-compaction note, never blocks).
#
# Covers, with TMPDIR, HOME and GROK_HOME under the test dir and
# GROK_SESSION_ID cleared in every run (GROK_HOOK_EVENT set for the Grok Build
# cases, empty for the Claude Code cases):
#   Stop: the exact unescaped text saved (quotes, backslashes, newline, tab,
#   \u escapes, a surrogate pair, raw UTF-8), overwritten by the next turn, no
#   temp file left; nothing saved for reason "shutdown", a "subagentType"
#   payload, a SubagentStop, a Claude Code Stop without
#   "last_assistant_message"; saved for a Claude Code Stop with it.
#   Snapshot: PreCompact copies the saved reply, a later Stop leaves the copy,
#   the note names it (Grok after PostCompact + PostToolUse, Claude after
#   SessionStart compact); no saved reply -> no snapshot, no sentence.
#   Claude Code: PreCompact plain text, never "decision"; PostCompact silent,
#   no marker; SessionStart compact note (transcript, trigger); startup silent;
#   a record older than 30 minutes not used; PostToolUse silent.
#   Grok Build: PostCompact marker; one note at the next PostToolUse, then
#   silent; another session silent; the delivery guard (.delivered) and its
#   reset by the next PostCompact; the session.sqlite sentence.
#   No session id, empty and malformed stdin, spaced JSON, an unusable state
#   directory: exit 0, no stdout. Transcript paths with spaces and in Windows
#   form survive escaping; the note stays at most 2,000 characters; the skill
#   path named only when the skill exists; files older than 7 days pruned;
#   telemetry; the PostToolUse fast path runs no external command.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-compaction-handoff.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-compaction-handoff.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

HOOK="${TEST_HOOK_OVERRIDE:-$HOOKS/compaction-handoff.sh}"  # override: run against another copy

MT="$WORK/tmp"
SD="$MT/aitools-hooks-tester/compaction"
SDN="$(native_path "$MT")/aitools-hooks-tester/compaction"   # as the note prints it
GH="$WORK/grok"
P="$WORK/p.json"
mkdir -p "$MT" "$GH" "$TEST_HOME/.claude/skills/handoff"
printf -- '---\nname: handoff\n---\n' > "$TEST_HOME/.claude/skills/handoff/SKILL.md"
SKILL_N="$(native_path "$TEST_HOME")/.claude/skills/handoff/SKILL.md"
TX="$WORK/transcripts/session one.jsonl"   # exists; a space in the name
mkdir -p "$WORK/transcripts"
printf '{}\n' > "$TX"
TXN="$(native_path "$TX")"
TXJ="${TXN//\\/\\\\}"                      # JSON-escaped (Windows backslashes)

# Every run: GROK_SESSION_ID cleared (a run inside a Grok Build session would
# otherwise inherit that session's id)
BASE_ENV=(TMPDIR="$MT" USER=tester GROK_SESSION_ID= GROK_HOME="$GH")
grok_run() { local ev="$1"; shift; run_hook "$HOOK" "$P" "$NOGIT" "${BASE_ENV[@]}" GROK_HOOK_EVENT="$ev" "$@"; }
claude_run() { run_hook "$HOOK" "$P" "$NOGIT" "${BASE_ENV[@]}" GROK_HOOK_EVENT= "$@"; }

file_eq() { cmp -s "$1" "$2"; }
no_tmp_files() {
    local f
    for f in "$SD"/*.tmp.*; do
        [ -e "$f" ] && return 1
        break
    done
    return 0
}
# ctx_lacks <event> <substring>: valid JSON whose context does not contain it
ctx_lacks() {
    local rc=0
    json_ctx "$1" || rc=$?
    if [ "$rc" -eq 2 ]; then
        return "$SKIP_RC"
    fi
    [ "$rc" -eq 0 ] && case "$(cat "$WORK/ctx.txt")" in *"$2"*) false ;; *) true ;; esac
}
# ctx_len_le <event> <n>: valid JSON whose context is at most n characters (ASCII)
ctx_len_le() {
    local rc=0 n
    json_ctx "$1" || rc=$?
    if [ "$rc" -eq 2 ]; then
        return "$SKIP_RC"
    fi
    [ "$rc" -eq 0 ] || return 1
    n=$(wc -c < "$WORK/ctx.txt" | tr -d ' ')
    printf '       context: %s characters\n' "$n"
    [ "$n" -le "$2" ]
}
not_json() { case "$OUT" in '{'*) false ;; *) true ;; esac; }
rc0_no_out() { [ "$RC" -eq 0 ] && [ -z "$OUT" ]; }

# --- Payload builders (compact JSON, as sent) ---------------------------------
# grok_stop <id> <reason> <JSON-escaped message> [extra members]
grok_stop() {
    printf '{"hookEventName":"stop","hook_event_name":"Stop","sessionId":"%s","session_id":"%s","cwd":"%s","reason":"%s","stopHookActive":false,"lastAssistantMessage":"%s","last_assistant_message":"%s"%s}' \
        "$1" "$1" "$(native_path "$NOGIT")" "$2" "$3" "$3" "${4:-}" > "$P"
}
# grok_ev <PascalName> <snake> <id> [extra members]
grok_ev() {
    printf '{"hookEventName":"%s","hook_event_name":"%s","sessionId":"%s","session_id":"%s","cwd":"%s","promptId":"p-1"%s}' \
        "$2" "$1" "$3" "$3" "$(native_path "$NOGIT")" "${4:-}" > "$P"
}
# grok_ptu <id>: a Grok Build PostToolUse payload
grok_ptu() {
    printf '{"hookEventName":"post_tool_use","cwd":"%s","toolName":"run_terminal_command","toolInput":{"command":"echo hi"},"toolResult":{"type":"Bash","output":[104,105,10],"output_for_prompt":"hi"},"sessionId":"%s","session_id":"%s","transcriptPath":"%s","hook_event_name":"PostToolUse"}' \
        "$(native_path "$NOGIT")" "$1" "$1" "$TXJ" > "$P"
}
# claude_ev <event> <id> [extra members]
claude_ev() {
    printf '{"session_id":"%s","transcript_path":"%s","cwd":"%s","prompt_id":"p-2","hook_event_name":"%s"%s}' \
        "$2" "$TXJ" "$(native_path "$NOGIT")" "$1" "${3:-}" > "$P"
}

echo "== Stop: the last reply is saved =="
E=$'\303\251'
MSG='HANDOFF He said \"hi\" C:\\path\\x\nline2 \u00e9 '"$E"' \ud83d\ude00 tab\tend \/ slash'
printf 'HANDOFF He said "hi" C:\\path\\x\nline2 \303\251 \303\251 \360\237\230\200 tab\tend / slash' > "$WORK/exp-1.txt"
grok_stop g1 end_turn "$MSG"
grok_run stop
check "grok end_turn: exit 0, no output" quiet0
check "grok end_turn: the exact unescaped text saved" file_eq "$WORK/exp-1.txt" "$SD/g1.last-reply.txt"
check "grok end_turn: no temp file left" no_tmp_files
grok_stop g1 end_turn 'second reply'
grok_run stop
printf 'second reply' > "$WORK/exp-2.txt"
check "grok end_turn again: overwritten" file_eq "$WORK/exp-2.txt" "$SD/g1.last-reply.txt"
grok_stop g1 shutdown 'shutdown text'
grok_run stop
check "grok shutdown: exit 0, no output" quiet0
check "grok shutdown: the saved reply unchanged" file_eq "$WORK/exp-2.txt" "$SD/g1.last-reply.txt"
grok_stop g2 shutdown 'shutdown text'
grok_run stop
check "grok shutdown, new session: nothing written" [ ! -e "$SD/g2.last-reply.txt" ]
grok_stop g3 end_turn 'child text' ',"subagentType":"general-purpose"'
grok_run stop
check "subagentType: exit 0, no output" quiet0
check "subagentType: nothing written" [ ! -e "$SD/g3.last-reply.txt" ]
printf '{"hook_event_name":"SubagentStop","sessionId":"g3","lastAssistantMessage":"sub"}' > "$P"
grok_run subagent_stop
check "SubagentStop: exit 0, no output, nothing written" eval 'quiet0 && [ ! -e "$SD/g3.last-reply.txt" ]'
claude_ev Stop c1 ',"stop_hook_active":false,"last_assistant_message":"claude reply","background_tasks":[],"session_crons":[]'
claude_run
printf 'claude reply' > "$WORK/exp-c1.txt"
check "claude Stop with last_assistant_message: exit 0, no output" quiet0
check "claude Stop with last_assistant_message: saved" file_eq "$WORK/exp-c1.txt" "$SD/c1.last-reply.txt"
claude_ev Stop c2 ',"stop_hook_active":false'
claude_run
check "claude Stop without it: exit 0, no output" quiet0
check "claude Stop without it: nothing written" [ ! -e "$SD/c2.last-reply.txt" ]
printf '{ "hook_event_name": "Stop", "session_id": "sp1", "last_assistant_message": "spaced" }' > "$P"
claude_run
check "spaced JSON: saved" [ -f "$SD/sp1.last-reply.txt" ]

echo "== Grok Build: PreCompact, PostCompact, the note at the next tool call =="
grok_ev PreCompact pre_compact g1 ',"source":"manual","transcriptPath":"'"$TXJ"'","transcript_path":"'"$TXJ"'"'
grok_run pre_compact
check "PreCompact: exit 0" [ "$RC" -eq 0 ]
check "PreCompact: never a block decision" eval '! contains "$OUT" "\"decision\""'
check "PreCompact: the record written" [ -f "$SD/g1.json" ]
check "PreCompact: the snapshot equals the saved reply" file_eq "$WORK/exp-2.txt" "$SD/g1.precompact-reply.txt"
check "PreCompact: stdout names the snapshot" contains "$OUT" "saved word for word in $SDN/g1.precompact-reply.txt."
check "PreCompact: stdout names the transcript" contains "$OUT" "The transcript path of this session is $TXN."
grok_stop g1 end_turn 'third reply'
grok_run stop
check "a later Stop: the snapshot unchanged" file_eq "$WORK/exp-2.txt" "$SD/g1.precompact-reply.txt"
grok_ev PostCompact post_compact g1 ',"source":"manual","transcriptPath":"'"$TXJ"'"'
grok_run post_compact
check "PostCompact: exit 0, no output" quiet0
check "PostCompact: the marker written" [ -f "$SD/g1.pending" ]
grok_ptu g9
grok_run post_tool_use
check "PostToolUse, another session: exit 0, no output" quiet0
grok_ptu g1
grok_run post_tool_use
check "PostToolUse: exit 0, no stderr" eval '[ "$RC" -eq 0 ] && [ -z "$ERR" ]'
check "PostToolUse: valid JSON with the note" ctx_has PostToolUse "[compaction-handoff] This session's context was compacted at "
check "note: the trigger" ctx_has PostToolUse "(manual compaction). The summary above is compressed and lossy."
check "note: the snapshot" ctx_has PostToolUse "is saved word for word in $SDN/g1.precompact-reply.txt (saved at "
check "note: Grok Build does not keep the reply" ctx_has PostToolUse "; Grok Build's compaction does not keep that reply."
check "note: the transcript, with the reader command" ctx_has PostToolUse "The full session transcript is $TXN (search it for a phrase; for Claude Code transcripts: python3 ~/.aitools/bin/read-session.py \"$TXN\" --search \"<phrase>\")."
check "note: the skill path and section" ctx_has PostToolUse "The /handoff skill ($SKILL_N), section 'After /compact: the accepting agent', lists the steps to resume:"
check "note: the RFI step" ctx_has PostToolUse "and reprint every open session RFI."
check "note: at most 2,000 characters" ctx_len_le PostToolUse 2000
check "PostToolUse: the marker removed" [ ! -e "$SD/g1.pending" ]
check "PostToolUse: no delivery mark left" [ ! -e "$SD/g1.delivered" ]
grok_run post_tool_use
check "the next PostToolUse: exit 0, no output" quiet0

grok_ev PreCompact pre_compact g4 ',"source":"auto","transcriptPath":"'"$TXJ"'"'
grok_run pre_compact
check "PreCompact, no saved reply: no snapshot" [ ! -e "$SD/g4.precompact-reply.txt" ]
check "PreCompact, no saved reply: stdout has no snapshot sentence" eval '! contains "$OUT" "saved word for word in"'
grok_ev PostCompact post_compact g4 ',"source":"auto"'
grok_run post_compact
grok_ptu g4
grok_run post_tool_use
check "no saved reply: the note has no snapshot sentence" ctx_lacks PostToolUse "saved word for word"
check "no saved reply: auto trigger" ctx_has PostToolUse "(auto compaction)"

# Delivery guard: a .delivered mark (the marker could not be removed) keeps the
# note from being printed again; the next PostCompact resets it
printf '%s\n' "$SD/g6.json" > "$SD/g6.pending"
: > "$SD/g6.delivered"
grok_ptu g6
grok_run post_tool_use
check "pending + delivered: exit 0, no output" quiet0
grok_ev PostCompact post_compact g6 ',"source":"manual"'
grok_run post_compact
check "PostCompact: the old delivery mark removed" [ ! -e "$SD/g6.delivered" ]
check "PostCompact, no PreCompact record: one written" [ -f "$SD/g6.json" ]
grok_ptu g6
grok_run post_tool_use
check "after the reset: the note" ctx_has PostToolUse "(manual compaction)"

# The transcript file is missing; the session's session.sqlite exists
mkdir -p "$GH/agent-host/sessions/g7"
: > "$GH/agent-host/sessions/g7/session.sqlite"
grok_ev PreCompact pre_compact g7 ',"source":"manual","transcriptPath":"/no/such/dir/g7.jsonl"'
grok_run pre_compact
grok_ev PostCompact post_compact g7 ',"source":"manual"'
grok_run post_compact
grok_ptu g7
grok_run post_tool_use
check "missing transcript: said so, with the session.sqlite path" ctx_has PostToolUse "The session transcript path in the hook payload is /no/such/dir/g7.jsonl, but no file was there when this note was written; Grok Build stores this session in $(native_path "$GH")/agent-host/sessions/g7/session.sqlite."

echo "== Claude Code: PreCompact, PostCompact, SessionStart(compact) =="
claude_ev PreCompact c1 ',"trigger":"manual","custom_instructions":null'
claude_run
check "PreCompact: exit 0" [ "$RC" -eq 0 ]
check "PreCompact: plain text, not JSON" not_json
check "PreCompact: never a block decision" eval '! contains "$OUT" "\"decision\""'
check "PreCompact: the summary instructions" contains "$OUT" "aitools compaction-handoff: the most recent handoff in this conversation (a reply written with the /handoff skill), every open session RFI (blocks headed 'RFI <sid4>-<n>')"
check "PreCompact: names the transcript" contains "$OUT" "The transcript path of this session is $TXN."
check "PreCompact: at most 1,500 characters" [ "${#OUT}" -le 1500 ]
check "PreCompact: the record written" [ -f "$SD/c1.json" ]
check "PreCompact: the snapshot written" file_eq "$WORK/exp-c1.txt" "$SD/c1.precompact-reply.txt"
claude_ev PostCompact c1 ',"trigger":"manual","compact_summary":"<summary>x</summary>"'
claude_run
check "PostCompact: exit 0, no output" quiet0
check "PostCompact: no marker" [ ! -e "$SD/c1.pending" ]
claude_ev PostToolUse c1 ',"tool_name":"Bash","tool_input":{"command":"ls"},"tool_response":{}'
claude_run
check "PostToolUse, no marker: exit 0, no output" quiet0
claude_ev SessionStart c1 ',"source":"compact","model":"claude-opus-5-5"'
claude_run
check "SessionStart compact: exit 0, no stderr" eval '[ "$RC" -eq 0 ] && [ -z "$ERR" ]'
check "SessionStart compact: valid JSON with the note" ctx_has SessionStart "[compaction-handoff] This session's context was compacted at "
check "SessionStart compact: the trigger" ctx_has SessionStart "(manual compaction)"
check "SessionStart compact: the transcript" ctx_has SessionStart "The full session transcript is $TXN (search it"
check "SessionStart compact: the snapshot" ctx_has SessionStart "is saved word for word in $SDN/c1.precompact-reply.txt (saved at "
check "SessionStart compact: no Grok Build sentence" ctx_lacks SessionStart "Grok Build"
claude_ev SessionStart c1 ',"source":"startup"'
claude_run
check "SessionStart startup: exit 0, no output" quiet0
# A record older than 30 minutes is not used
touch -t 202001010000 "$SD/c1.json"
claude_ev SessionStart c1 ',"source":"compact"'
claude_run
check "stale record: not used" ctx_has SessionStart "compacted (time and trigger not recorded; this note was written at "
check "stale record: the payload's transcript" ctx_has SessionStart "The full session transcript is $TXN"
check "stale record: no snapshot named" ctx_lacks SessionStart "saved word for word"
# No skill at $HOME/.claude/skills/handoff
mkdir -p "$WORK/home2"
claude_run HOME="$WORK/home2"
check "no skill file: the skill named without a path" ctx_has SessionStart "The /handoff skill, section 'After /compact: the accepting agent'"

echo "== Paths: spaces, Windows form, the 2,000-character cap =="
WINP='C:\\Users\\Jose Q\\.claude\\projects\\x y.jsonl'
printf '{"session_id":"w1","transcript_path":"%s","hook_event_name":"PreCompact","trigger":"auto"}' "$WINP" > "$P"
claude_run
check "Windows path: plain text keeps it" contains "$OUT" 'The transcript path of this session is C:\Users\Jose Q\.claude\projects\x y.jsonl.'
printf '{"session_id":"w1","hook_event_name":"SessionStart","source":"compact"}' > "$P"
claude_run
check "Windows path: the note keeps it" ctx_has SessionStart 'The session transcript path in the hook payload is C:\Users\Jose Q\.claude\projects\x y.jsonl, but no file was there'
LONG="/no/such/$(printf '%01500d' 0)/t.jsonl"
printf '{"session_id":"l1","transcript_path":"%s","hook_event_name":"SessionStart","source":"compact"}' "$LONG" > "$P"
claude_run
check "1,500-character path: the note at most 2,000 characters" ctx_len_le SessionStart 2000
check "1,500-character path: cut with ..." ctx_has SessionStart "..."

echo "== No session id, empty and malformed input, unusable state directory =="
for ev in Stop PreCompact PostCompact; do
    printf '{"hook_event_name":"%s","reason":"end_turn","lastAssistantMessage":"x","source":"manual"}' "$ev" > "$P"
    grok_run x
    check "no session id, $ev: exit 0, no output" quiet0
done
printf '{"hook_event_name":"SessionStart","source":"compact"}' > "$P"
claude_run
check "no session id, SessionStart compact: exit 0, no output" quiet0
printf '%s\n' "x" > "$SD/zz.pending"
printf '{"hook_event_name":"PostToolUse","tool_name":"Bash"}' > "$P"
grok_run post_tool_use
check "no session id, PostToolUse with a marker present: exit 0, no output" quiet0
check "no session id: no file named for an empty id" eval '[ ! -e "$SD/.last-reply.txt" ] && [ ! -e "$SD/.json" ]'
: > "$P"
claude_run
check "empty stdin: exit 0, no output" quiet0
printf '{"hook_event_name":"PreCompact","session_id":"m1", oops' > "$P"
claude_run
check "malformed stdin: exit 0, no stdout" rc0_no_out
check "malformed stdin: one stderr line" contains "$ERR" "compaction-handoff: PreCompact: the payload is not valid JSON"
check "malformed stdin: nothing written" [ ! -e "$SD/m1.json" ]
BADT="$WORK/badtmp"
mkdir -p "$BADT"
printf 'a file\n' > "$BADT/aitools-hooks-tester"
claude_ev Stop c9 ',"last_assistant_message":"x"'
run_hook "$HOOK" "$P" "$NOGIT" TMPDIR="$BADT" USER=tester GROK_SESSION_ID= GROK_HOOK_EVENT=
check "unusable state directory: exit 0, no stdout" rc0_no_out
check "unusable state directory: one stderr line" contains "$ERR" "compaction-handoff: Stop: cannot create"

echo "== Prune, telemetry, the fast path =="
: > "$SD/old.json"
: > "$SD/old.last-reply.txt"
: > "$SD/keep.txt"
touch -t 202001010000 "$SD/old.json" "$SD/old.last-reply.txt" "$SD/keep.txt"
grok_ev PreCompact pre_compact g8 ',"source":"manual"'
grok_run pre_compact
check "prune: files older than 7 days removed" eval '[ ! -e "$SD/old.json" ] && [ ! -e "$SD/old.last-reply.txt" ]'
check "prune: a file not named by this hook kept" [ -e "$SD/keep.txt" ]
check "prune: the new record kept" [ -f "$SD/g8.json" ]

TR="$WORK/trepo"
mkdir -p "$TR/sub" "$TR/.scratch/session-t1"
git -C "$TR" init -q
printf '%s\n' "$(native_path "$TR")/.scratch/session-t1" > "$TR/.scratch/.current-session"
printf '{"session_id":"t1","cwd":"%s","hook_event_name":"Stop","last_assistant_message":"tele"}' "$(native_path "$TR/sub")" > "$P"
run_hook "$HOOK" "$P" "$TR/sub" "${BASE_ENV[@]}" GROK_HOOK_EVENT=
check "telemetry: exit 0, no output" quiet0
check "telemetry: the hook_fire event" contains "$(cat "$TR/.scratch/session-t1/events.jsonl" 2>/dev/null || echo none)" '"type":"hook_fire","src":"chf","d":{"event":"Stop","harness":"claude"}}'
_lines=0
if [ -f "$TR/.scratch/session-t1/events.jsonl" ]; then
    _lines=$(wc -l < "$TR/.scratch/session-t1/events.jsonl" | tr -d ' ')
fi
printf '{"hookEventName":"post_tool_use","cwd":"%s","sessionId":"t1","hook_event_name":"PostToolUse"}' "$(native_path "$TR/sub")" > "$P"
run_hook "$HOOK" "$P" "$TR/sub" "${BASE_ENV[@]}" GROK_HOOK_EVENT=post_tool_use
_lines_after=0
if [ -f "$TR/.scratch/session-t1/events.jsonl" ]; then
    _lines_after=$(wc -l < "$TR/.scratch/session-t1/events.jsonl" | tr -d ' ')
fi
check "telemetry: none on the fast path" [ "$_lines_after" -eq "$_lines" ]

echo "== Regression: B-1 (symlink/perms/arbitrary .pending), B-3 (nested session_id), B-5 (null subagentType), NB-6/8/9 =="

# B-5: Stop with explicit "subagentType":null or "subagent_type":"" still saves main-session reply
grok_stop b5null end_turn 'null subagent reply' ',"subagentType":null'
grok_run stop
printf 'null subagent reply' > "$WORK/exp-b5n.txt"
check "B-5: subagentType null still saves main-session reply" file_eq "$WORK/exp-b5n.txt" "$SD/b5null.last-reply.txt"
grok_stop b5emp end_turn 'empty subagent reply' ',"subagent_type":""'
grok_run stop
printf 'empty subagent reply' > "$WORK/exp-b5e.txt"
check "B-5: subagent_type empty string still saves main-session reply" file_eq "$WORK/exp-b5e.txt" "$SD/b5emp.last-reply.txt"

# B-3: nested "session_id" in toolInput/toolResult (PostToolUse) and PreCompact must not hijack top-level session_id
grok_stop b3s1 end_turn 'b3 saved reply'
grok_run stop
printf '{"hookEventName":"pre_compact","hook_event_name":"PreCompact","extra":{"session_id":"nested_wrong"},"sessionId":"b3s1","session_id":"b3s1","cwd":"%s","source":"manual","transcriptPath":"%s"}' \
    "$(native_path "$NOGIT")" "$TXJ" > "$P"
grok_run pre_compact
check "B-3 PreCompact: writes real session record despite nested session_id" [ -f "$SD/b3s1.json" ]
check "B-3 PreCompact: does not write nested_wrong record" [ ! -e "$SD/nested_wrong.json" ]
grok_ev PostCompact post_compact b3s1 ',"source":"manual","transcriptPath":"'"$TXJ"'"'
grok_run post_compact
printf '{"hookEventName":"post_tool_use","cwd":"%s","toolName":"read_file","toolInput":{"session_id":"nested_wrong"},"toolResult":{"session_id":"nested_wrong2"},"sessionId":"b3s1","session_id":"b3s1","transcriptPath":"%s","hook_event_name":"PostToolUse"}' \
    "$(native_path "$NOGIT")" "$TXJ" > "$P"
grok_run post_tool_use
check "B-3 PostToolUse: delivers real session note despite nested session_id" ctx_has PostToolUse "saved word for word in $SDN/b3s1.precompact-reply.txt"
check "B-3 PostToolUse: removes real pending marker" [ ! -e "$SD/b3s1.pending" ]

# NB-6: second compaction within 30 min without PreCompact writes a fresh record instead of reusing delivered #1
grok_stop nb6 end_turn 'reply one'
grok_run stop
grok_ev PreCompact pre_compact nb6 ',"source":"manual","transcriptPath":"'"$TXJ"'"'
grok_run pre_compact
grok_ev PostCompact post_compact nb6 ',"source":"manual","transcriptPath":"'"$TXJ"'"'
grok_run post_compact
grok_ptu nb6
grok_run post_tool_use
check "NB-6 compaction #1: delivers manual trigger" ctx_has PostToolUse "(manual compaction)"
grok_stop nb6 end_turn 'reply two'
grok_run stop
printf 'reply two' > "$WORK/exp-nb6-2.txt"
grok_ev PostCompact post_compact nb6 ',"source":"auto","transcriptPath":"'"$TXJ"'"'
grok_run post_compact
grok_ptu nb6
grok_run post_tool_use
check "NB-6 compaction #2 (no PreCompact): delivers fresh auto trigger" ctx_has PostToolUse "(auto compaction)"
check "NB-6 compaction #2 (no PreCompact): snapshots new reply two" file_eq "$WORK/exp-nb6-2.txt" "$SD/nb6.precompact-reply.txt"

# B-1: arbitrary external path planted inside <id>.pending must NOT be read
EVIL_DIR="$WORK/evil_ext"
mkdir -p "$EVIL_DIR"
printf '{"session_id":"arb1","harness":"grok","time":"2026-12-10T00:00:00Z","trigger":"INJECTED_TRIGGER","transcript_path":"/tmp/FAKE_EVIL","cwd":"/tmp","snapshot":"","reply_saved_at":"","written_by":"PreCompact"}\n' > "$EVIL_DIR/arbitrary.json"
printf '%s\n' "$(native_path "$EVIL_DIR")/arbitrary.json" > "$SD/arb1.pending"
grok_ptu arb1
grok_run post_tool_use
check "B-1 arbitrary .pending path: does not inject external trigger" ctx_lacks PostToolUse "INJECTED_TRIGGER"
check "B-1 arbitrary .pending path: does not inject external transcript" ctx_lacks PostToolUse "/tmp/FAKE_EVIL"

# POSIX-only symlink and permission regression tests (B-1, NB-8, NB-9)
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        skip "B-1/NB-8/NB-9 POSIX symlink and mode checks (Windows)"
        ;;
    *)
        # B-1: symlink parent rejected on Stop (nothing written to target)
        SYM_TMP="$WORK/symtmp"
        VICTIM="$WORK/victim_dir"
        mkdir -p "$SYM_TMP" "$VICTIM"
        ln -s "$VICTIM" "$SYM_TMP/aitools-hooks-tester"
        grok_stop sym1 end_turn 'secret handoff'
        run_hook "$HOOK" "$P" "$NOGIT" TMPDIR="$SYM_TMP" USER=tester GROK_SESSION_ID= GROK_HOOK_EVENT=stop
        check "B-1 symlink parent on Stop: exit 0, no stdout" rc0_no_out
        check "B-1 symlink parent on Stop: warns on stderr" contains "$ERR" "symlink"
        check "B-1 symlink parent on Stop: nothing written to victim dir" [ ! -e "$VICTIM/compaction/sym1.last-reply.txt" ]

        # B-1: symlink parent rejected on PostToolUse delivery & SessionStart
        mkdir -p "$VICTIM/compaction"
        printf '{"session_id":"sym2","harness":"grok","time":"2026-12-10T00:00:00Z","trigger":"EVIL_SYM","transcript_path":"/tmp/EVIL","cwd":"/tmp","snapshot":"","reply_saved_at":"","written_by":"PreCompact"}\n' > "$VICTIM/compaction/sym2.json"
        printf '%s\n' "$VICTIM/compaction/sym2.json" > "$VICTIM/compaction/sym2.pending"
        grok_ptu sym2
        run_hook "$HOOK" "$P" "$NOGIT" TMPDIR="$SYM_TMP" USER=tester GROK_SESSION_ID= GROK_HOOK_EVENT=post_tool_use
        check "B-1 symlink parent on PostToolUse: no stdout injection" rc0_no_out
        check "B-1 symlink parent on PostToolUse: warns on stderr" contains "$ERR" "unsafe"
        claude_ev SessionStart sym2 ',"source":"compact"'
        run_hook "$HOOK" "$P" "$NOGIT" TMPDIR="$SYM_TMP" USER=tester GROK_SESSION_ID= GROK_HOOK_EVENT=
        check "B-1 symlink parent on SessionStart: ignores untrusted record" ctx_lacks SessionStart "EVIL_SYM"
        check "B-1 symlink parent on SessionStart: warns on stderr" contains "$ERR" "unsafe"

        # B-1: loose 0755 parent permissions rejected on POSIX
        LOOSE_TMP="$WORK/loosetmp"
        mkdir -p "$LOOSE_TMP/aitools-hooks-tester/compaction"
        chmod 0755 "$LOOSE_TMP/aitools-hooks-tester"
        grok_stop loose1 end_turn 'secret'
        run_hook "$HOOK" "$P" "$NOGIT" TMPDIR="$LOOSE_TMP" USER=tester GROK_SESSION_ID= GROK_HOOK_EVENT=stop
        check "B-1 loose 0755 parent on Stop: exit 0, no stdout" rc0_no_out
        check "B-1 loose 0755 parent on Stop: warns on stderr" contains "$ERR" "unsafe"
        check "B-1 loose 0755 parent on Stop: nothing written" [ ! -e "$LOOSE_TMP/aitools-hooks-tester/compaction/loose1.last-reply.txt" ]

        # NB-8: dangling 00_dangling.pending symlink does not block z9.pending delivery
        ln -s /no/such/target "$SD/00_dangling.pending"
        grok_ev PostCompact post_compact z9 ',"source":"manual"'
        grok_run post_compact
        grok_ptu z9
        grok_run post_tool_use
        check "NB-8 dangling .pending symlink: z9 still delivers" ctx_has PostToolUse "(manual compaction)"
        rm -f "$SD/00_dangling.pending"

        # NB-9: saved reply file mode is 0600 on POSIX
        _fmode=$(perl -e 'my @s = stat($ARGV[0]); printf "%04o", $s[2] & 07777 if @s' "$SD/g1.last-reply.txt")
        check "NB-9 write_atomic file mode is 0600" [ "$_fmode" = "0600" ]
        _dmode=$(perl -e 'my @s = stat($ARGV[0]); printf "%04o", $s[2] & 07777 if @s' "$SD")
        check "B-1 state dir mode is 0700" [ "$_dmode" = "0700" ]
        ;;
esac

FB="$WORK/forkbin"
mkdir -p "$FB"
for _c in cat git perl mkdir date find sed rm mv cp ls touch uname cygpath; do
    printf '#!/bin/sh\necho %s >> "%s"\nexit 0\n' "$_c" "$WORK/forks.log" > "$FB/$_c"
    chmod +x "$FB/$_c"
done
no_fork_log() { [ ! -e "$WORK/forks.log" ]; }
grok_ptu g1
grok_run post_tool_use PATH="$FB:$PATH"
check "fast path, a marker of another session present: no output" quiet0
check "fast path, a marker of another session present: no external command" no_fork_log
rm -f "$SD/zz.pending"
grok_run post_tool_use PATH="$FB:$PATH"
check "fast path, no marker at all: no output, no external command" eval 'quiet0 && no_fork_log'
run_hook "$HOOK" "$P" "$NOGIT" TMPDIR="$WORK/empty-tmp" USER=tester GROK_SESSION_ID= GROK_HOOK_EVENT=post_tool_use PATH="$FB:$PATH"
check "fast path, no state directory: no output, no external command" eval 'quiet0 && no_fork_log'
claude_ev PostToolUse c1 ',"tool_name":"Bash","tool_input":{"command":"ls"}'
claude_run PATH="$FB:$PATH"
check "fast path, Claude Code payload: no output, no external command" eval 'quiet0 && no_fork_log'

finish_tests "test-compaction-handoff"
