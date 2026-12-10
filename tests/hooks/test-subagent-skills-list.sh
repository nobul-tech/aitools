#!/usr/bin/env bash
# test-subagent-skills-list.sh -- tests for shared/hooks/subagent-skills-list.sh
# (SubagentStart, matcher ""; injects the skills list, never blocks).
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
# empty and malformed stdin; no skill directory at all; the fallback text when
# perl fails. Every run: exit 0, one line of valid JSON with hookEventName
# "SubagentStart", no stderr unless the fallback ran.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-subagent-skills-list.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-subagent-skills-list.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

HOOK="${TEST_HOOK_OVERRIDE:-$HOOKS/subagent-skills-list.sh}"  # override: run against another copy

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

rc0_quiet_err() { [ "$RC" -eq 0 ] && [ -z "$ERR" ]; }  # exit 0, no stderr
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
    n=$(wc -c < "$WORK/ctx.txt" | tr -d ' ')
    printf '       context: %s characters\n' "$n"
    [ "$n" -le "$2" ]
}

# --- Fixtures -----------------------------------------------------------------
H="$TEST_HOME"
GH="$WORK/grok"
PROJ="$WORK/proj"
CU="$H/.claude/skills"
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
run_hook "$HOOK" "$P" "$NOGIT" GROK_HOME="$GH" CLAUDE_PROJECT_DIR="$PROJ"
check "exit 0" [ "$RC" -eq 0 ]
check "no stderr" [ -z "$ERR" ]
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
check "project block first, labelled" ctx_has SubagentStart "$(native_path "$PROJ")/.claude/skills (project; each skill is"
check "scanned line lists the directories in order" ctx_has SubagentStart "Skill directories scanned: $(native_path "$PROJ")/.claude/skills, $(native_path "$CU"), $(native_path "$H")/.aitools/skills, $(native_path "$GH")/skills, $(native_path "$GH")/bundled/skills."
check "project block before the grok bundled block" in_order "$OUT" "(project;" "(grok bundled;"

echo "== project from the payload cwd's git toplevel, and telemetry =="
GP="$WORK/gitproj"
mkdir -p "$GP/sub" "$WORK/sess"
if git init -q "$GP" >/dev/null 2>&1; then
    mkskill "$GP/.claude/skills/gitskill" "name: gitskill" "description: From the git toplevel."
    mkdir -p "$GP/.scratch"
    printf '%s\n' "$(native_path "$WORK/sess")" > "$GP/.scratch/.current-session"
    printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SubagentStart"}' "$(native_path "$GP/sub")" > "$P"
    run_hook "$HOOK" "$P" "$NOGIT" GROK_HOME="$GH" CLAUDE_PROJECT_DIR=
    check "exit 0, no stderr" rc0_quiet_err
    check "git toplevel skill listed as project" ctx_has SubagentStart "- gitskill: From the git toplevel."
    # the same cwd with every / sent as \/ (a JSON encoder may escape slashes)
    perl -pe 's{/}{\\/}g' "$P" > "$WORK/p-esc.json"
    run_hook "$HOOK" "$WORK/p-esc.json" "$NOGIT" GROK_HOME="$GH" CLAUDE_PROJECT_DIR=
    check "cwd with escaped slashes: exit 0, no stderr" rc0_quiet_err
    check "cwd with escaped slashes: git toplevel skill listed" ctx_has SubagentStart "- gitskill: From the git toplevel."
    check "telemetry: one hook_fire event, src ssl" file_has '"type":"hook_fire","src":"ssl"' "$WORK/sess/events.jsonl"
    check "telemetry: d carries skills, total, chars, truncated" file_has_re '"d":\{"skills":[0-9]+,"total":[0-9]+,"chars":[0-9]+,"truncated":0\}' "$WORK/sess/events.jsonl"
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
run_hook "$HOOK" "$P" "$NOGIT" HOME="$H2" GROK_HOME="$WORK/nogrok" CLAUDE_PROJECT_DIR=
check "60 long skills: exit 0, no stderr" rc0_quiet_err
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
run_hook "$HOOK" "$P" "$NOGIT" HOME="$H3" GROK_HOME="$WORK/nogrok" CLAUDE_PROJECT_DIR=
check "320 long skills: exit 0, no stderr" rc0_quiet_err
check "320 long skills: at most 9,000 characters" ctx_len_le SubagentStart 9000
check "320 long skills: descriptions left out" ctx_lacks SubagentStart "Long description"
check "320 long skills: the 'more skills not listed' line" ctx_has SubagentStart "more skills not listed: list the SKILL.md files under the directories above.)"
check "320 long skills: scanned line kept" ctx_has SubagentStart "Skill directories scanned: $(native_path "$H3")/.claude/skills."

echo "== bad input and no skill directories =="
: > "$P"
run_hook "$HOOK" "$P" "$NOGIT" GROK_HOME="$GH" CLAUDE_PROJECT_DIR="$PROJ"
check "empty stdin: exit 0, no stderr" rc0_quiet_err
check "empty stdin: the list" ctx_has SubagentStart "- plain: Plain one-line description."
printf '{"cwd":' > "$P"
run_hook "$HOOK" "$P" "$NOGIT" GROK_HOME="$GH" CLAUDE_PROJECT_DIR="$PROJ"
check "malformed stdin: exit 0, no stderr" rc0_quiet_err
check "malformed stdin: the list" ctx_has SubagentStart "- grokone: Grok user skill."
printf '{"cwd":"%s"}' "$(native_path "$NOGIT")" > "$P"
run_hook "$HOOK" "$P" "$NOGIT" HOME="$WORK/emptyhome" GROK_HOME="$WORK/nogrok" CLAUDE_PROJECT_DIR=
check "no skill directory: exit 0, no stderr" rc0_quiet_err
check "no skill directory: one line" one_line
check "no skill directory: valid JSON saying so" ctx_has SubagentStart "found no skills when this subagent started"

echo "== fallback: the scan fails =="
mkdir -p "$WORK/fakebin"
printf '#!/usr/bin/env bash\necho broken\nexit 2\n' > "$WORK/fakebin/perl"
chmod +x "$WORK/fakebin/perl"
run_hook "$HOOK" "$P" "$NOGIT" GROK_HOME="$GH" CLAUDE_PROJECT_DIR="$PROJ" PATH="$WORK/fakebin:$PATH"
check "perl fails: exit 0" [ "$RC" -eq 0 ]
check "perl fails: one line" one_line
check "perl fails: fallback text" ctx_has SubagentStart "could not build the skills list when this subagent started (the scan failed: perl exit 2;"
check "perl fails: names the existing directories" ctx_has SubagentStart "Skill directories that exist: $(native_path "$PROJ")/.claude/skills, $(native_path "$CU"),"
check "perl fails: one diagnostic line on stderr" [ "$ERR" = "subagent-skills-list: the scan failed: perl exit 2" ]

finish_tests "test-subagent-skills-list"
