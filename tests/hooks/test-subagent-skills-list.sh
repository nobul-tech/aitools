#!/usr/bin/env bash
# test-subagent-skills-list.sh -- end-to-end tests for subagent-skills-list via
# shared/hooks/dispatch.py (ait_hooks.hooks.subagent_skills_list; SubagentStart
# on claude-code and PostToolUse on grok-tui; injects the skills list strictly
# on child-scoped events, never blocks).
#
# Covers, with fixture skill directories under an isolated HOME, GROK_HOME and
# CLAUDE_PROJECT_DIR: every frontmatter shape (plain, double- and
# single-quoted over several lines, >, >-, |-, CRLF, no name key, name not the
# directory name); nested skills one and two levels below a non-skill
# directory; non-skill, dot and .bak. directories skipped; retired names
# skipped in the user directories but kept in the project directory; a name in
# two directories listed once, at the higher-precedence one; the project found
# from the payload cwd's git toplevel, and the telemetry event; the 9,000
# character budget (cut descriptions; the "more skills not listed" line);
# empty and malformed stdin; no skill directory at all; in-process scanning
# with no perl dependency; child-scoping invariants (never fires on parent
# PreToolUse or disabled Antigravity pre_model). Every SubagentStart run:
# exit 0, one line of valid JSON with hookEventName "SubagentStart" whose
# additionalContext mirrors stderr on claude-code.
# PostToolUse (the Grok Build channel), with TMPDIR under the test dir: no
# output for a main-session payload (Grok or Claude Code shape, also with
# "subagentType" only inside a string value), for other events and for a child
# with no usable id, and no external shell command on the fast path; the list
# once per child id ("sessionId", "session_id", $GROK_SESSION_ID), with
# hookEventName "PostToolUse", the same body as the SubagentStart list and a
# sanitized marker name; spaced JSON and a large payload; an unwritable marker
# directory (list printed, warning logged to subagent-skills-list.log); markers
# older than 7 days removed; PR #205 regressions (B-2 0700 + symlink refusal,
# B-4 UTF-8 path + em-dash without mojibake, NB-4 null/empty subagentType,
# NB-10 PROJECT == HOME and unset HOME); the "event" telemetry field.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-subagent-skills-list.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-subagent-skills-list.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-subagent-skills-list: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

# mkskill <dir> <frontmatter line>...: write <dir>/SKILL.md with that frontmatter
mkskill() {
    local d="$1"
    shift
    mkdir -p "$d"
    {
        printf -- '---\n'
        printf '%s\n' "$@"
        printf -- '---\n\n# Body\n'
    } > "$d/SKILL.md"
}

rc0_quiet_err() { [ "$RC" -eq 0 ] && [ -z "$ERR" ]; }  # exit 0, no stderr (grok-tui)
rc0_mirrors_ss() { [ "$RC" -eq 0 ] && ctx_is SubagentStart "$ERR"; }  # claude-code SubagentStart mirrors stderr
file_has() { grep -F -- "$1" "$2" >/dev/null; }        # file_has <text> <file>
file_has_re() { grep -E -- "$1" "$2" >/dev/null; }     # file_has_re <ERE> <file>

# one_line: OUT is a single line
one_line() { case "$OUT" in *$'\n'*) false ;; *) true ;; esac; }

# ctx_lacks <event> <substring>: valid JSON whose context does not contain it
ctx_lacks() {
    local rc=0
    json_ctx "$1" || rc=$?
    if [ "$rc" -eq 2 ]; then
        return "$SKIP_RC"
    fi
    [ "$rc" -eq 0 ] && case "$(cat "$WORK/ctx.txt")" in *"$2"*) false ;; *) true ;; esac
}

# ctx_len_le <event> <n>: valid JSON whose context is at most n characters (ASCII fixtures)
ctx_len_le() {
    local rc=0 n
    json_ctx "$1" || rc=$?
    if [ "$rc" -eq 2 ]; then
        return "$SKIP_RC"
    fi
    [ "$rc" -eq 0 ] || return 1
    # \r dropped: on Windows the Python decoder in json_ctx writes text-mode CRLF
    n=$(tr -d '\r' < "$WORK/ctx.txt" | wc -c | tr -d ' ')
    printf '       context: %s characters\n' "$n"
    [ "$n" -le "$2" ]
}

# --- Fixtures -----------------------------------------------------------------
H="$TEST_HOME"
GH="$WORK/grok"
GHN="$(native_path "$GH")"
PROJ="$WORK/proj"
PROJN="$(native_path "$PROJ")"
NOGROKN="$(native_path "$WORK/nogrok")"
CU="$H/.claude/skills"
SSL_LOG="$TEST_HOME/.aitools/logs/subagent-skills-list.log"
DISPATCH_LOG="$TEST_HOME/.aitools/logs/hook-dispatch.log"
mkdir -p "$PROJ" "$GH"

mkskill "$CU/plain" "name: plain" "description: Plain one-line description."
mkskill "$CU/dq" "name: dq" "description: \"Double quoted over" "  several lines with \\\"escaped\\\" quotes.\""
mkskill "$CU/sq" "name: sq" "description: 'Single quoted it''s" "  fine.'"
mkskill "$CU/folded" "name: folded" "description: >-" "  Folded block" "  over lines."
mkskill "$CU/folded2" "name: folded2" "description: >" "  Folded with metadata" "  after." "metadata:" "  short-description: \"not this\""
mkskill "$CU/literal" "name: literal" "description: |-" "  Literal block" "  kept on one line."
mkskill "$CU/noname" "description: No name key."
mkskill "$CU/dirname-x" "name: other-name" "description: Name differs from dir."
mkskill "$CU/synced/abc-123/nested-skill" "name: nested-skill" "description: Two levels down."
mkskill "$CU/group/onelevel" "name: onelevel" "description: One level down."
mkdir -p "$CU/notaskill"
printf 'not a skill\n' > "$CU/notaskill/README.md"
mkskill "$CU/.hidden" "name: hidden" "description: Dot dir."
mkskill "$CU/old.bak.2026-11-15T183001Z" "name: oldbak" "description: Backup dir."
mkskill "$CU/retiredskill" "name: retiredskill" "description: Retired in user scope."
mkdir -p "$CU/crlf"
printf -- '---\r\nname: crlf\r\ndescription: CRLF file.\r\n---\r\n' > "$CU/crlf/SKILL.md"
mkdir -p "$H/.aitools/skills"
mkskill "$CU/retiredonly" "name: retiredonly" "description: Retired, user scope only."
printf '# aitools skills manifest v1\nplain\tshared\nretiredskill\tretired\nretiredonly\tretired\n' > "$H/.aitools/skills/.aitools-skills-manifest"
mkskill "$H/.aitools/skills/retiredskill" "name: retiredskill" "description: Retired in harness scope."
mkskill "$H/.aitools/skills/harnessonly" "name: harnessonly" "description: Only in the harness copy."
mkskill "$PROJ/.claude/skills/retiredskill" "name: retiredskill" "description: Retired but project."
mkskill "$PROJ/.claude/skills/dup" "name: dup" "description: Dup from project."
mkskill "$GH/skills/dup" "name: dup" "description: Dup from grok."
mkskill "$GH/skills/grokone" "name: grokone" "description: Grok user skill."
mkskill "$GH/bundled/skills/bundledone" "name: bundledone" "description: Grok bundled skill."
mkdir -p "$GH/bundled/skills/shared/lib"

P="$WORK/p.json"
printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SubagentStart","agent_id":"a1","agent_type":"general-purpose"}' "$(native_path "$NOGIT")" > "$P"

echo "== full fixture: shapes, nesting, skips, precedence =="
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN"
check "exit 0" [ "$RC" -eq 0 ]
check "stdout additionalContext mirrors stderr on claude-code" ctx_is SubagentStart "$ERR"
check "one line of output" one_line
check "valid SubagentStart JSON with the header" ctx_has SubagentStart "[skills-list] Skills available to you"
check "plain description" ctx_has SubagentStart "- plain: Plain one-line description."
check "double-quoted over two lines, escapes undone" ctx_has SubagentStart '- dq: Double quoted over several lines with "escaped" quotes.'
check "single-quoted over two lines, '' undone" ctx_has SubagentStart "- sq: Single quoted it's fine."
check "folded >- block" ctx_has SubagentStart "- folded: Folded block over lines."
check "folded > block followed by metadata" ctx_has SubagentStart "- folded2: Folded with metadata after."
check "metadata not read as the description" ctx_lacks SubagentStart "not this"
check "literal |- block" ctx_has SubagentStart "- literal: Literal block kept on one line."
check "CRLF file" ctx_has SubagentStart "- crlf: CRLF file."
check "no name key: the directory name" ctx_has SubagentStart "- noname: No name key."
check "name differs from the directory: [dir] shown" ctx_has SubagentStart "- other-name [dirname-x]: Name differs from dir."
check "nested two levels down, under its container" ctx_has SubagentStart "$(native_path "$CU")/synced/abc-123 (claude user, nested;"
check "nested two levels down: listed" ctx_has SubagentStart "- nested-skill: Two levels down."
check "nested one level down: listed" ctx_has SubagentStart "- onelevel: One level down."
check "non-skill directory skipped" ctx_lacks SubagentStart "notaskill"
check "dot directory skipped" ctx_lacks SubagentStart "Dot dir."
check ".bak. directory skipped" ctx_lacks SubagentStart "Backup dir."
check "retired name skipped in the claude user directory" ctx_lacks SubagentStart "Retired in user scope."
check "retired name only in user scope: not listed at all" ctx_lacks SubagentStart "retiredonly"
check "retired name skipped in the harness directory" ctx_lacks SubagentStart "Retired in harness scope."
check "retired name kept in the project directory" ctx_has SubagentStart "- retiredskill: Retired but project."
check "harness-only skill listed" ctx_has SubagentStart "- harnessonly: Only in the harness copy."
check "duplicate listed at the project directory" ctx_has SubagentStart "- dup: Dup from project."
check "duplicate not listed again at the grok directory" ctx_lacks SubagentStart "Dup from grok."
check "grok user skill" ctx_has SubagentStart "- grokone: Grok user skill."
check "grok bundled skill" ctx_has SubagentStart "- bundledone: Grok bundled skill."
check "bundled shared/ is not a skill" ctx_lacks SubagentStart "- shared"
check "project block first, labelled" ctx_has SubagentStart "$PROJN/.claude/skills (project; each skill is"
check "scanned line lists the directories in order" ctx_has SubagentStart "Skill directories scanned: $PROJN/.claude/skills, $(native_path "$CU"), $(native_path "$H")/.aitools/skills, $GHN/skills, $GHN/bundled/skills."
check "project block before the grok bundled block" in_order "$OUT" "(project;" "(grok bundled;"

echo "== project from the payload cwd's git toplevel, and telemetry =="
GP="$WORK/gitproj"
mkdir -p "$GP/sub"
if git init -q "$GP" >/dev/null 2>&1; then
    mkskill "$GP/.claude/skills/gitskill" "name: gitskill" "description: From the git toplevel."
    printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SubagentStart"}' "$(native_path "$GP/sub")" > "$P"
    run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR=
    check "exit 0, stdout mirrors stderr" rc0_mirrors_ss
    check "git toplevel skill listed as project" ctx_has SubagentStart "- gitskill: From the git toplevel."
    # the same cwd with every / sent as \/ (a JSON encoder may escape slashes)
    perl -pe 's{/}{\\/}g' "$P" > "$WORK/p-esc.json"
    run_dispatch claude-code SubagentStart "$WORK/p-esc.json" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR=
    check "cwd with escaped slashes: exit 0, stdout mirrors stderr" rc0_mirrors_ss
    check "cwd with escaped slashes: git toplevel skill listed" ctx_has SubagentStart "- gitskill: From the git toplevel."
    EV_SS="$GP/.scratch/session-s1/events.jsonl"
    check "telemetry: one hook_fire event, src ssl" file_has '"type":"hook_fire","src":"ssl"' "$EV_SS"
    check "telemetry: d carries skills, total, chars, truncated" file_has_re '"d":\{"skills":[0-9]+,"total":[0-9]+,"chars":[0-9]+,"truncated":0\}' "$EV_SS"
    check "telemetry: the SubagentStart event is named" file_has '"src":"ssl","event":"SubagentStart"' "$EV_SS"
    printf '{"sessionId":"tel-child","cwd":"%s","subagentType":"general-purpose","hook_event_name":"PostToolUse"}' "$(native_path "$GP/sub")" > "$P"
    run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok GROK_HOME="$GHN" CLAUDE_PROJECT_DIR= TMPDIR="$WORK/tmp-git" USER=tester USERNAME=tester GROK_SESSION_ID=
    check "telemetry: a PostToolUse child run, exit 0, no stderr" rc0_quiet_err
    EV_PTU="$GP/.scratch/session-tel-child/events.jsonl"
    check "telemetry: the PostToolUse event is named" file_has '"src":"ssl","event":"PostToolUse"' "$EV_PTU"
else
    skip "git init failed: git toplevel and telemetry cases"
fi

echo "== budget: descriptions cut, then skills dropped =="
printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SubagentStart"}' "$(native_path "$NOGIT")" > "$P"
LONG="Long description"
i=0
while [ "$i" -lt 28 ]; do
    LONG="$LONG word$i"
    i=$((i + 1))
done
# LONG is about 220 characters
# 60 skills at 160 characters are about 10,300: the cut steps down until it fits
H2="$WORK/home2"
i=0
while [ "$i" -lt 60 ]; do
    mkskill "$H2/.claude/skills/skill-$i" "name: skill-$i" "description: $LONG"
    i=$((i + 1))
done
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list HOME="$H2" GROK_HOME="$NOGROKN" CLAUDE_PROJECT_DIR=
check "60 long skills: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "60 long skills: at most 9,000 characters" ctx_len_le SubagentStart 9000
check "60 long skills: every skill listed" ctx_has SubagentStart "- skill-59: Long"
check "60 long skills: descriptions cut with ..." ctx_has SubagentStart "..."
check "60 long skills: cut below 160 characters" ctx_lacks SubagentStart "word18"
check "60 long skills: cut no shorter than needed (word14, past 100 characters, kept)" ctx_has SubagentStart "word14"
check "60 long skills: no 'more skills' line" ctx_lacks SubagentStart "more skills not listed"
# 320 skills with long names do not fit even without descriptions
H3="$WORK/home3"
i=0
while [ "$i" -lt 320 ]; do
    mkskill "$H3/.claude/skills/a-rather-long-skill-name-$i" "name: a-rather-long-skill-name-$i" "description: $LONG"
    i=$((i + 1))
done
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list HOME="$H3" GROK_HOME="$NOGROKN" CLAUDE_PROJECT_DIR=
check "320 long skills: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "320 long skills: at most 9,000 characters" ctx_len_le SubagentStart 9000
check "320 long skills: descriptions left out" ctx_lacks SubagentStart "Long description"
check "320 long skills: the 'more skills not listed' line" ctx_has SubagentStart "more skills not listed: list the SKILL.md files under the directories above.)"
check "320 long skills: scanned line kept" ctx_has SubagentStart "Skill directories scanned: $(native_path "$H3")/.claude/skills."

echo "== bad input, no skill directories, no perl dependency, child-scoping invariants =="
: > "$P"
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN"
check "empty stdin: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "empty stdin: the list" ctx_has SubagentStart "- plain: Plain one-line description."
rm -f "$DISPATCH_LOG"
printf '{"cwd":' > "$P"
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN"
check "malformed stdin: fails open silently (exit 0, no output)" quiet0
# cat fails when the log is missing; the "none" sentinel then fails contains
check "malformed stdin: warning logged to hook-dispatch.log" contains "$(cat "$DISPATCH_LOG" 2>/dev/null || echo none)" "corrupt stdin"
printf '{"cwd":"%s"}' "$(native_path "$NOGIT")" > "$P"
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list HOME="$WORK/emptyhome" GROK_HOME="$NOGROKN" CLAUDE_PROJECT_DIR=
check "no skill directory: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "no skill directory: one line" one_line
check "no skill directory: valid JSON saying so" ctx_has SubagentStart "found no skills when this subagent started"

# Python subagent_skills_list scans in-process with zero external perl dependency
mkdir -p "$WORK/fakebin"
printf '#!/usr/bin/env bash\necho broken\nexit 2\n' > "$WORK/fakebin/perl"
chmod +x "$WORK/fakebin/perl"
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN" PATH="$WORK/fakebin:$PATH"
check "broken perl on PATH: in-process Python scanner still exits 0" [ "$RC" -eq 0 ]
check "broken perl on PATH: still lists skills" ctx_has SubagentStart "- plain: Plain one-line description."

# Child-scoping invariants (Review Focus #6): never fires on parent PreToolUse or disabled Antigravity pre_model
printf '{"session_id":"p1","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"hi"}}' "$(native_path "$NOGIT")" > "$P"
run_dispatch claude-code PreToolUse "$P" "$NOGIT" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN"
check "parent PreToolUse(Agent) on claude-code: silent" quiet0
printf '{"sessionId":"p2","cwd":"%s","hookEventName":"pre_tool_use","toolName":"spawn_subagent","toolInput":{"subagentType":"general-purpose","prompt":"hi"}}' "$(native_path "$NOGIT")" > "$P"
run_dispatch grok-tui PreToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN"
check "parent PreToolUse(spawn_subagent) on grok-tui: silent" quiet0
printf '{"conversationId":"ag1","invocationNum":0,"workspaceRoots":["%s"]}' "$(native_path "$NOGIT")" > "$P"
run_dispatch antigravity PreInvocation "$P" "$NOGIT" --hook subagent-skills-list-antigravity GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN"
check "antigravity PreInvocation with antigravity_enabled=false: exit 0, no skills injected" eval '[ "$RC" -eq 0 ] && ! contains "$OUT" "[skills-list]"'

echo "== PostToolUse: the Grok Build channel, once per child =="
MT="$WORK/tmp"                              # TMPDIR of these runs
MD="$MT/aitools-hooks-tester/skills-list"   # their marker directory
mkdir -p "$MT"
# GROK_SESSION_ID= in every run: a run from inside a Grok Build session would
# otherwise inherit that session's id
PTU_ENV=(GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN" TMPDIR="$MT" USER=tester USERNAME=tester GROK_SESSION_ID=)

# ptu <file> <members>: a Grok Build PostToolUse payload (compact, as sent),
# <members> inserted after toolResult, each with a leading comma
ptu() {
    printf '{"hookEventName":"post_tool_use","cwd":"%s","toolName":"run_terminal_command","toolInput":{"command":"echo hi"},"toolResult":{"type":"Bash","output":[104,105,10],"output_for_prompt":"hi"}%s,"hook_event_name":"PostToolUse"}' \
        "$(native_path "$NOGIT")" "$2" > "$1"
}
# no_fork_log: the fast path started no command from the fake PATH below
no_fork_log() { [ ! -e "$WORK/forks.log" ]; }
# same_list_body: the PostToolUse context ($WORK/ptu-ctx.txt) and the
# SubagentStart context ($WORK/ss-ctx.txt) differ only in the header line
same_list_body() {
    [ -s "$WORK/ptu-ctx.txt" ] && [ -s "$WORK/ss-ctx.txt" ] || return "$SKIP_RC"
    [ "$(sed -n '2,$p' "$WORK/ptu-ctx.txt")" = "$(sed -n '2,$p' "$WORK/ss-ctx.txt")" ]
}
FB="$WORK/forkbin"
mkdir -p "$FB"
for _c in cat git perl mkdir date find sed; do
    printf '#!/bin/sh\necho %s >> "%s"\nexit 0\n' "$_c" "$WORK/forks.log" > "$FB/$_c"
    chmod +x "$FB/$_c"
done

ptu "$P" ',"sessionId":"main-1","subagentTypeX":1,"session_id":"main-1"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "main session (no subagentType): exit 0, no output" quiet0
check "main session: no marker directory created" [ ! -e "$MT/aitools-hooks-tester" ]
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}" PATH="$FB:$PATH"
check "main session: no output with cat, git, perl, mkdir, date, find, sed faked" quiet0
check "main session: the fast path ran no external command" no_fork_log
ptu "$P" ',"sessionId":"main-1","toolNote":"he wrote \"subagentType\": \"general-purpose\""'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "main session, subagentType only inside a string value: no output" quiet0
printf '{"session_id":"cc-1","transcript_path":"/x/cc-1.jsonl","cwd":"%s","permission_mode":"default","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"d","prompt":"p","subagent_type":"general-purpose"},"tool_response":{"content":[]},"tool_use_id":"t1","agent_id":"a1","agent_type":"general-purpose"}' \
    "$(native_path "$NOGIT")" > "$P"
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "Claude Code subagent PostToolUse (agent_id, agent_type, no subagentType): no output" quiet0
check "Claude Code payload: no marker directory created" [ ! -e "$MT/aitools-hooks-tester" ]

ptu "$P" ',"sessionId":"child-1","subagentType":"general-purpose","session_id":"child-1"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "child, first tool call: exit 0, no stderr" rc0_quiet_err
check "child, first tool call: one line" one_line
check "child, first tool call: PostToolUse JSON with the first-tool-call header" ctx_has PostToolUse "[skills-list] Skills available to you, gathered at this subagent's first tool call by the aitools hook subagent-skills-list, because Grok Build delivers no SubagentStart context (user rule delegation.md, D-DEL15). To use one, Read its SKILL.md and follow it."
check "child, first tool call: the list" ctx_has PostToolUse "- plain: Plain one-line description."
check "child, first tool call: not the SubagentStart header" ctx_lacks PostToolUse "when this subagent started"
check "child, first tool call: marker created" [ -f "$MD/child-1" ]
: > "$WORK/ptu-ctx.txt"
if json_ctx PostToolUse; then cp "$WORK/ctx.txt" "$WORK/ptu-ctx.txt"; fi
printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SubagentStart"}' "$(native_path "$NOGIT")" > "$WORK/p-ss.json"
run_dispatch claude-code SubagentStart "$WORK/p-ss.json" "$NOGIT" --hook subagent-skills-list "${PTU_ENV[@]}"
: > "$WORK/ss-ctx.txt"
if json_ctx SubagentStart; then cp "$WORK/ctx.txt" "$WORK/ss-ctx.txt"; fi
check "child, first tool call: the same list as SubagentStart, only the header differs" same_list_body
ptu "$P" ',"sessionId":"child-1","subagentType":"general-purpose","session_id":"child-1"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "the same child again: exit 0, no output" quiet0
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}" PATH="$FB:$PATH"
check "the same child again, commands faked: no output, no external command" eval 'quiet0 && no_fork_log'
ptu "$P" ',"sessionId":"child-2","subagentType":"general-purpose","session_id":"child-2"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "a second child: exit 0, no stderr" rc0_quiet_err
check "a second child: the list again" ctx_has PostToolUse "- grokone: Grok user skill."
check "a second child: its own marker" [ -f "$MD/child-2" ]
ptu "$P" ',"subagentType":"general-purpose","session_id":"child-3"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "child id from session_id: the list" ctx_has PostToolUse "[skills-list] Skills available to you, gathered at this subagent's first tool call"
check "child id from session_id: marker" [ -f "$MD/child-3" ]
ptu "$P" ',"subagentType":"general-purpose"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}" GROK_SESSION_ID=child-env
check "child id from GROK_SESSION_ID: the list" ctx_has PostToolUse "[skills-list] Skills available to you, gathered at this subagent's first tool call"
check "child id from GROK_SESSION_ID: marker" [ -f "$MD/child-env" ]
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "child payload with no session id: exit 0, no output" quiet0
ptu "$P" ',"sessionId":".","subagentType":"general-purpose"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "child id \".\": exit 0, no output" quiet0
ptu "$P" ',"sessionId":"../evil/x","subagentType":"general-purpose"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "child id with / and ..: the list" ctx_has PostToolUse "- plain: Plain one-line description."
check "child id with / and ..: sanitized marker name" [ -f "$MD/.._evil_x" ]
check "child id with / and ..: nothing written outside the marker directory" [ ! -e "$MT/aitools-hooks-tester/evil" ]
printf '{"hook_event_name": "PostToolUse", "sessionId": "child-sp", "cwd": "%s", "subagentType": "general-purpose"}' "$(native_path "$NOGIT")" > "$P"
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "spaced JSON: the list" ctx_has PostToolUse "- plain: Plain one-line description."
check "spaced JSON: marker" [ -f "$MD/child-sp" ]
perl -e 'my $a = join(",", map { 97 + $_ % 26 } 1 .. 40000); my $c = $ARGV[0];
    print qq({"hookEventName":"post_tool_use","sessionId":"child-big","cwd":"$c","toolResult":{"output":[$a],"output_for_prompt":"), "x" x 40000,
        qq("},"subagentType":"general-purpose","hook_event_name":"PostToolUse","tool_response":{"output":[$a]}});' "$(native_path "$NOGIT")" > "$P"
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "large child payload (about 360 KB): exit 0, no stderr" rc0_quiet_err
check "large child payload: the list" ctx_has PostToolUse "- bundledone: Grok bundled skill."
check "large child payload: marker" [ -f "$MD/child-big" ]

for _ev in PreToolUse Stop SubagentStop; do
    printf '{"sessionId":"other-%s","cwd":"%s","subagentType":"general-purpose","hook_event_name":"%s"}' "$_ev" "$(native_path "$NOGIT")" "$_ev" > "$P"
    run_dispatch grok-tui "$_ev" "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
    check "$_ev payload from a child: exit 0, no output" quiet0
    check "$_ev payload from a child: no marker" [ ! -e "$MD/other-$_ev" ]
done

: > "$WORK/notadir"
rm -f "$SSL_LOG"
ptu "$P" ',"sessionId":"child-nodir","subagentType":"general-purpose"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}" TMPDIR="$WORK/notadir"
check "unwritable marker directory: exit 0, no stderr" rc0_quiet_err
check "unwritable marker directory: the list, printed once (one line)" one_line
check "unwritable marker directory: PostToolUse list" ctx_has PostToolUse "- plain: Plain one-line description."
# cat fails when the log is missing; the "none" sentinel then fails contains
check "unwritable marker directory: warning logged to subagent-skills-list.log" contains "$(cat "$SSL_LOG" 2>/dev/null || echo none)" "subagent-skills-list: cannot create the marker directory"

mkdir -p "$MD"
printf 'x' > "$MD/old-child"
printf 'x' > "$MD/fresh-child"
perl -e 'my $t = time - 8 * 86400; utime($t, $t, $ARGV[0]) or exit 1' "$MD/old-child"
ptu "$P" ',"sessionId":"child-prune","subagentType":"general-purpose"'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "prune: exit 0, no stderr" rc0_quiet_err
check "prune: a marker older than 7 days removed" [ ! -e "$MD/old-child" ]
check "prune: a fresh marker kept" [ -f "$MD/fresh-child" ]
check "prune: the new marker created" [ -f "$MD/child-prune" ]

echo "== Regression: B-2 (0700 + symlink refusal), B-4 (UTF-8 path + em-dash), NB-4 (null subagentType), NB-10 (HOME edge cases) =="

# NB-4: "subagentType":null and "subagentType":"" quiet-exit (do not inject on main session)
ptu "$P" ',"sessionId":"null-st","subagentType":null'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "NB-4: subagentType null quiet-exits" quiet0
ptu "$P" ',"sessionId":"empty-st","subagentType":""'
run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}"
check "NB-4: subagentType empty string quiet-exits" quiet0

# B-4: UTF-8 directory path + UTF-8 em-dash description must not corrupt path to mojibake
_CAFE=$'caf\303\251'
_MOJIBAKE=$'\303\203\302\251'
_EMDASH=$'\342\200\224'
U8_PROJ="$WORK/$_CAFE"
mkskill "$U8_PROJ/.claude/skills/u8-skill" "name: u8-skill" "description: Test $_EMDASH em-dash description."
printf '{"session_id":"u8-1","cwd":"%s","hook_event_name":"SubagentStart"}' "$(native_path "$NOGIT")" > "$P"
run_dispatch claude-code SubagentStart "$P" "$NOGIT" --hook subagent-skills-list HOME="$WORK/emptyhome" GROK_HOME="$NOGROKN" CLAUDE_PROJECT_DIR="$(native_path "$U8_PROJ")"
check "B-4 UTF-8 path + em-dash: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "B-4 UTF-8 path + em-dash: no UTF-8 mojibake in JSON output" eval '! contains "$OUT" "$_MOJIBAKE" && ! contains "$OUT" "\\u00c3\\u00a9"'
check "B-4 UTF-8 path + em-dash: preserves UTF-8 path verbatim" ctx_has SubagentStart "$(native_path "$U8_PROJ")/.claude/skills"
check "B-4 UTF-8 path + em-dash: preserves em-dash verbatim" ctx_has SubagentStart "- u8-skill: Test $_EMDASH em-dash description."

# NB-10: PROJECT == HOME honors retired manifest; unset HOME does not crash
printf '{"session_id":"ph-1","cwd":"%s","hook_event_name":"SubagentStart"}' "$(native_path "$H")" > "$P"
run_dispatch claude-code SubagentStart "$P" "$H" --hook subagent-skills-list GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$(native_path "$H")"
check "NB-10 PROJECT == HOME: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "NB-10 PROJECT == HOME: retired user skill stays skipped" ctx_lacks SubagentStart "Retired in user scope."
printf '{"session_id":"nh-1","cwd":"%s","hook_event_name":"SubagentStart"}' "$PROJN" > "$P"
RC=0
(cd "$NOGIT" && env -u HOME -u USERPROFILE \
    CURSOR_PLUGIN_ROOT="" CURSOR_VERSION="" CURSOR_PROJECT_DIR="" GROK_HOOK_EVENT="" \
    GROK_HOME="$GHN" CLAUDE_PROJECT_DIR="$PROJN" AITOOLS_LOG_DIR="$(native_path "$WORK/logs-nh")" \
    "$PYBIN" "$(native_path "$DISPATCH")" --harness claude-code --event SubagentStart --hook subagent-skills-list \
    < "$P" > "$WORK/out.txt" 2> "$WORK/err.txt") || RC=$?
OUT="$(tr -d '\r' < "$WORK/out.txt")"
ERR="$(tr -d '\r' < "$WORK/err.txt")"
check "NB-10 unset HOME: exit 0, stdout mirrors stderr" rc0_mirrors_ss
check "NB-10 unset HOME: still lists project block" ctx_has SubagentStart "$PROJN/.claude/skills (project;"
check "NB-10 unset HOME: still lists project skill dup" ctx_has SubagentStart "- dup"

# B-2: POSIX 0700 mode check and symlink refusal (must not delete files through symlink)
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        skip "B-2 POSIX 0700 and symlink refusal checks (Windows)"
        ;;
    *)
        _pmode=$(perl -e 'my @s = stat($ARGV[0]); printf "%04o", $s[2] & 07777 if @s' "$MT/aitools-hooks-tester")
        _dmode=$(perl -e 'my @s = stat($ARGV[0]); printf "%04o", $s[2] & 07777 if @s' "$MD")
        check "B-2 shared parent dir mode is 0700" [ "$_pmode" = "0700" ]
        check "B-2 skills-list dir mode is 0700" [ "$_dmode" = "0700" ]

        SYM_TMP="$WORK/ssl-symtmp"
        VICTIM="$WORK/ssl-victim"
        mkdir -p "$SYM_TMP" "$VICTIM/skills-list"
        printf 'precious\n' > "$VICTIM/skills-list/old-file"
        perl -e 'my $t = time - 10 * 86400; utime($t, $t, $ARGV[0]) or exit 1' "$VICTIM/skills-list/old-file"
        ln -s "$VICTIM" "$SYM_TMP/aitools-hooks-tester"
        rm -f "$SSL_LOG"
        ptu "$P" ',"sessionId":"sym-child","subagentType":"general-purpose"'
        run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}" TMPDIR="$SYM_TMP"
        check "B-2 symlink parent: exit 0 and still prints list" ctx_has PostToolUse "- plain: Plain one-line description."
        # cat fails when the log is missing; the "none" sentinel then fails contains
        check "B-2 symlink parent: warns in subagent-skills-list.log" contains "$(cat "$SSL_LOG" 2>/dev/null || echo none)" "refusing unsafe marker directory"
        check "B-2 symlink parent: old file in target NOT deleted" [ -f "$VICTIM/skills-list/old-file" ]
        check "B-2 symlink parent: marker NOT created in target" [ ! -e "$VICTIM/skills-list/sym-child" ]

        # Symlink skills-list subdir also refused
        SYM_TMP2="$WORK/ssl-symtmp2"
        VICTIM2="$WORK/ssl-victim2"
        mkdir -p "$SYM_TMP2/aitools-hooks-tester" "$VICTIM2"
        chmod 0700 "$SYM_TMP2/aitools-hooks-tester"
        printf 'precious2\n' > "$VICTIM2/old-file2"
        perl -e 'my $t = time - 10 * 86400; utime($t, $t, $ARGV[0]) or exit 1' "$VICTIM2/old-file2"
        ln -s "$VICTIM2" "$SYM_TMP2/aitools-hooks-tester/skills-list"
        rm -f "$SSL_LOG"
        run_dispatch grok-tui PostToolUse "$P" "$NOGIT" --hook subagent-skills-list-grok "${PTU_ENV[@]}" TMPDIR="$SYM_TMP2"
        # cat fails when the log is missing; the "none" sentinel then fails contains
        check "B-2 symlink skills-list subdir: warns in subagent-skills-list.log" contains "$(cat "$SSL_LOG" 2>/dev/null || echo none)" "refusing unsafe marker directory"
        check "B-2 symlink skills-list subdir: old file in target NOT deleted" [ -f "$VICTIM2/old-file2" ]
        check "B-2 symlink skills-list subdir: marker NOT created in target" [ ! -e "$VICTIM2/sym-child" ]
        ;;
esac

finish_tests "test-subagent-skills-list"
