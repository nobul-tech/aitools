#!/usr/bin/env bash
# test-glossary-skill-guard.sh -- end-to-end tests for glossary-skill-guard
# via shared/hooks/dispatch.py (ait_hooks.hooks.glossary_skill_guard;
# PreToolUse capabilities file_read|file_search; advisory, never blocks).
#
# Covers: Read of glossary.json / glossary.md, Grep with a glossary path, and
# Windows backslash glossary paths emit one valid JSON object whose
# hookSpecificOutput has hookEventName "PreToolUse" and an additionalContext
# naming /glossary skill (mirrored to stderr on claude-code for the transcript,
# empty stderr on grok-tui); exit 0. Grok Build read_file (tool_input.target_file)
# and grep (tool_input.path) of a glossary file get the same reminder under both
# grok-tui and claude-code compat; a Grok read_file of another file and a
# transcript_path ending in glossary.json are silent. Telemetry emits hook_warn
# (src "gsg"). Other paths, empty and malformed input: silent, exit 0.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-glossary-skill-guard.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-glossary-skill-guard.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-glossary-skill-guard: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

NOGIT_NATIVE="$(native_path "$NOGIT")"
COMMON="\"session_id\":\"s1\",\"cwd\":\"$NOGIT_NATIVE\",\"hook_event_name\":\"PreToolUse\""

echo "== glossary targets: reminder reaches Claude =="
for case_ in \
    "Read|file_path|/x/registries/glossary.json" \
    "Read|file_path|/x/reference/glossary.md" \
    "Grep|path|/x/registries/glossary.json" \
    "Read|file_path|C:\\\\x\\\\registries\\\\glossary.json"
do
    tool="${case_%%|*}"
    rest="${case_#*|}"
    key="${rest%%|*}"
    target="${rest#*|}"
    printf '{%s,"tool_name":"%s","tool_input":{"%s":"%s","pattern":"term"}}' "$COMMON" "$tool" "$key" "$target" > "$WORK/p.json"
    run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
    check "$tool $target: exit 0" [ "$RC" -eq 0 ]
    check "$tool $target: valid PreToolUse additionalContext naming /glossary" ctx_has PreToolUse "/glossary skill"
    check "$tool $target: stdout additionalContext mirrors stderr" ctx_is PreToolUse "$ERR"
done

echo "== Grok Build: read_file (target_file) and grep (path) =="
# Grok-shaped payloads (b2eb-1-gbprobe, 2026-12-10, grok 2.0.15 daemon route):
# camelCase keys plus the Claude Code snake_case aliases.
GROK_COMMON="\"sessionId\":\"g1\",\"session_id\":\"g1\",\"cwd\":\"$NOGIT_NATIVE\",\"workspaceRoot\":\"$NOGIT_NATIVE\",\"transcriptPath\":\"/x/agent-transcripts/g1/g1.jsonl\",\"transcript_path\":\"/x/agent-transcripts/g1/g1.jsonl\",\"hookEventName\":\"pre_tool_use\",\"hook_event_name\":\"PreToolUse\",\"toolInputTruncated\":false"
grok_payload() {  # grok_payload <tool> <tool_input JSON object> > file
    printf '{%s,"toolName":"%s","tool_name":"%s","toolInput":%s,"tool_input":%s}' "$GROK_COMMON" "$1" "$1" "$2" "$2"
}
grok_payload read_file '{"target_file":"/x/registries/glossary.json"}' > "$WORK/p.json"
run_dispatch grok-tui PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "Grok read_file target_file glossary.json (grok-tui): exit 0" [ "$RC" -eq 0 ]
check "Grok read_file target_file glossary.json (grok-tui): reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
check "Grok read_file target_file glossary.json (grok-tui): no stderr" [ -z "$ERR" ]

run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "Grok read_file target_file glossary.json (claude-code compat): exit 0" [ "$RC" -eq 0 ]
check "Grok read_file target_file glossary.json (claude-code compat): reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
check "Grok read_file target_file glossary.json (claude-code compat): stdout mirrors stderr" ctx_is PreToolUse "$ERR"

grok_payload grep '{"pattern":"term","path":"/x/reference/glossary.md","output_mode":"content"}' > "$WORK/p.json"
run_dispatch grok-tui PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "Grok grep path glossary.md (grok-tui): exit 0" [ "$RC" -eq 0 ]
check "Grok grep path glossary.md (grok-tui): reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
check "Grok grep path glossary.md (grok-tui): no stderr" [ -z "$ERR" ]

grok_payload read_file '{"target_file":"/x/registries/tool-ops.json"}' > "$WORK/p.json"
run_dispatch grok-tui PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "Grok read_file other file: exit 0, no output" quiet0

printf '{"transcript_path":"/x/glossary.json","tool_name":"grep","tool_input":{"pattern":"term"}}' > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "transcript_path ending in glossary.json is not a target: silent" quiet0

echo "== Telemetry (hook_warn event) =="
T_REPO="$WORK/repo"
mkdir -p "$T_REPO"
git -C "$T_REPO" init -q
printf '{"session_id":"gsg-sid","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/x/registries/glossary.json"}}' "$(native_path "$T_REPO")" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$T_REPO" --hook glossary-skill-guard
EV="$T_REPO/.scratch/session-gsg-sid/events.jsonl"
check "glossary warn telemetry emitted" contains "$(cat "$EV" 2>/dev/null || echo none)" '"type":"hook_warn","src":"gsg","d":{"target":"glossary.json"}'

echo "== other targets and bad input: silent =="
printf '{%s,"tool_name":"Read","tool_input":{"file_path":"/x/registries/tool-ops.json"}}' "$COMMON" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "other file: exit 0, no output" quiet0
: > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "empty input: exit 0, no output" quiet0
printf '{"tool_input":{"file_path":' > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "malformed input: exit 0, no output" quiet0

finish_tests "test-glossary-skill-guard"
