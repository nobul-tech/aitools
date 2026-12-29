#!/usr/bin/env bash
# test-glossary-skill-guard.sh -- end-to-end tests for glossary-skill-guard
# via shared/hooks/dispatch.py (ait_hooks.hooks.glossary_skill_guard;
# PreToolUse capabilities file_read|file_search; advisory, never blocks).
#
# Covers: Read/Grep of governed registries/glossary.json (POSIX, relative,
# Windows backslash, and symlinks resolving to registries/glossary.json) emit
# one valid JSON object whose hookSpecificOutput has hookEventName "PreToolUse"
# and an additionalContext naming /glossary skill (mirrored to stderr on
# claude-code for the transcript, empty stderr on grok-tui); exit 0. Grok Build
# read_file (tool_input.target_file) and grep (tool_input.path) of
# registries/glossary.json get the same reminder under both grok-tui and
# claude-code compat. Mandatory rule files (.claude/rules/glossary.md,
# shared/rules/glossary.md, /x/reference/glossary.md, glossary.md), non-registry
# glossary.json files (/x/other/glossary.json, /x/my-registries/glossary.json),
# a Grok read_file of another file, symlink loops, and a transcript_path ending
# in glossary.json are silent. Telemetry emits hook_warn (src "gsg"). Empty and
# malformed input: silent, exit 0.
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

echo "== governed registries/glossary.json targets: reminder reaches Claude =="
for case_ in \
    "Read|file_path|/x/registries/glossary.json" \
    "Grep|path|/x/registries/glossary.json" \
    "Read|file_path|C:\\\\x\\\\registries\\\\glossary.json" \
    "Read|file_path|registries/glossary.json"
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

grok_payload grep '{"pattern":"term","path":"/x/registries/glossary.json","output_mode":"content"}' > "$WORK/p.json"
run_dispatch grok-tui PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "Grok grep path registries/glossary.json (grok-tui): exit 0" [ "$RC" -eq 0 ]
check "Grok grep path registries/glossary.json (grok-tui): reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
check "Grok grep path registries/glossary.json (grok-tui): no stderr" [ -z "$ERR" ]

grok_payload grep '{"pattern":"term","path":".claude/rules/glossary.md","output_mode":"content"}' > "$WORK/p.json"
run_dispatch grok-tui PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "Grok grep .claude/rules/glossary.md: silent" quiet0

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

echo "== negative controls: glossary.md rules, non-registry glossary.json, other targets, bad input =="
for neg_target in \
    ".claude/rules/glossary.md" \
    "shared/rules/glossary.md" \
    "/x/reference/glossary.md" \
    "glossary.md" \
    "/x/other/glossary.json" \
    "/x/my-registries/glossary.json" \
    "glossary.json" \
    "/x/registries/tool-ops.json"
do
    printf '{%s,"tool_name":"Read","tool_input":{"file_path":"%s"}}' "$COMMON" "$neg_target" > "$WORK/p.json"
    run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
    check "negative control $neg_target: exit 0, no output" quiet0
done

POSIX_SYMLINKS=true
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) POSIX_SYMLINKS=false ;; esac
if $POSIX_SYMLINKS; then
    echo "== symlinks resolving to registries/glossary.json and loop fail-closed =="
    SYM_REPO="$WORK/symrepo"
    mkdir -p "$SYM_REPO/registries/sub"
    printf '{"terms":[]}\n' > "$SYM_REPO/registries/glossary.json"
    ln -s registries/glossary.json "$SYM_REPO/alias.json"
    ln -s registries/sub "$SYM_REPO/linkSrc"
    ln -s loop.json "$SYM_REPO/loop.json"
    for sym_target in "alias.json" "linkSrc/../glossary.json"; do
        printf '{"session_id":"gsg-sym","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"%s"}}' "$(native_path "$SYM_REPO")" "$sym_target" > "$WORK/p.json"
        run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
        check "symlink $sym_target: exit 0" [ "$RC" -eq 0 ]
        check "symlink $sym_target: reminder naming /glossary" ctx_has PreToolUse "/glossary skill"
    done
    printf '{"session_id":"gsg-loop","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"loop.json"}}' "$(native_path "$SYM_REPO")" > "$WORK/p.json"
    run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
    check "symlink loop: fail-closed silent, exit 0" quiet0
else
    skip "symlink glossary tests (Windows Git Bash)"
fi

: > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "empty input: exit 0, no output" quiet0
printf '{"tool_input":{"file_path":' > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$NOGIT" --hook glossary-skill-guard
check "malformed input: exit 0, no output" quiet0

finish_tests "test-glossary-skill-guard"
