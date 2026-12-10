#!/usr/bin/env bash
# test-glossary-skill-guard.sh -- tests for shared/hooks/glossary-skill-guard.sh
# (PreToolUse, matcher Read|Grep; advisory, never blocks).
#
# Covers: Read of glossary.json / glossary.md and Grep with a glossary path
# print one valid JSON object whose hookSpecificOutput has hookEventName
# "PreToolUse" (required by Claude Code; its absence made every reminder a
# non-blocking validation error) and an additionalContext naming /glossary;
# exit 0 and no stderr. Grok Build read_file (tool_input.target_file) and grep
# (tool_input.path) of a glossary file get the same reminder; a Grok read_file
# of another file and a transcript_path that ends in glossary.json are silent.
# Other paths, empty and malformed input: silent, exit 0.
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-glossary-skill-guard.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-glossary-skill-guard.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

HOOK="${TEST_HOOK_OVERRIDE:-$HOOKS/glossary-skill-guard.sh}"  # override: run against another copy

COMMON="\"session_id\":\"s1\",\"cwd\":\"$NOGIT\",\"hook_event_name\":\"PreToolUse\""

echo "== glossary targets: reminder reaches Claude =="
for case_ in "Read|file_path|/x/registries/glossary.json" "Read|file_path|/x/reference/glossary.md" "Grep|path|/x/registries/glossary.json"; do
    tool="${case_%%|*}"
    rest="${case_#*|}"
    key="${rest%%|*}"
    target="${rest#*|}"
    printf '{%s,"tool_name":"%s","tool_input":{"%s":"%s","pattern":"term"}}' "$COMMON" "$tool" "$key" "$target" > "$WORK/p.json"
    run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
    check "$tool $target: exit 0" [ "$RC" -eq 0 ]
    check "$tool $target: valid PreToolUse additionalContext naming /glossary" ctx_has PreToolUse "/glossary skill"
    check "$tool $target: no stderr" [ -z "$ERR" ]
done

echo "== Grok Build: read_file (target_file) and grep (path) =="
# Grok-shaped payloads (b2eb-1-gbprobe, 2026-12-10, grok 2.0.15 daemon route):
# camelCase keys plus the Claude Code snake_case aliases.
GROK_COMMON="\"sessionId\":\"g1\",\"session_id\":\"g1\",\"cwd\":\"$NOGIT\",\"workspaceRoot\":\"$NOGIT\",\"transcriptPath\":\"/x/agent-transcripts/g1/g1.jsonl\",\"transcript_path\":\"/x/agent-transcripts/g1/g1.jsonl\",\"hookEventName\":\"pre_tool_use\",\"hook_event_name\":\"PreToolUse\",\"toolInputTruncated\":false"
grok_payload() {  # grok_payload <tool> <tool_input JSON object> > file
    printf '{%s,"toolName":"%s","tool_name":"%s","toolInput":%s,"tool_input":%s}' "$GROK_COMMON" "$1" "$1" "$2" "$2"
}
grok_payload read_file '{"target_file":"/x/registries/glossary.json"}' > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "Grok read_file target_file glossary.json: exit 0" [ "$RC" -eq 0 ]
check "Grok read_file target_file glossary.json: reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
check "Grok read_file target_file glossary.json: no stderr" [ -z "$ERR" ]
grok_payload grep '{"pattern":"term","path":"/x/reference/glossary.md","output_mode":"content"}' > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "Grok grep path glossary.md: exit 0" [ "$RC" -eq 0 ]
check "Grok grep path glossary.md: reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
grok_payload read_file '{"target_file":"/x/registries/tool-ops.json"}' > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "Grok read_file other file: exit 0, no output" quiet0
printf '{"transcript_path":"/x/glossary.json","tool_name":"grep","tool_input":{"pattern":"term"}}' > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "transcript_path ending in glossary.json is not a target: silent" quiet0

echo "== other targets and bad input: silent =="
printf '{%s,"tool_name":"Read","tool_input":{"file_path":"/x/registries/tool-ops.json"}}' "$COMMON" > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "other file: exit 0, no output" quiet0
: > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "empty input: exit 0, no output" quiet0
printf '{"tool_input":{"file_path":' > "$WORK/p.json"
run_hook "$HOOK" "$WORK/p.json" "$NOGIT"
check "malformed input: exit 0, no output" quiet0

finish_tests "test-glossary-skill-guard"
