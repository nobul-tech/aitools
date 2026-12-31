#!/usr/bin/env bash
# test-delegation-duty-guard.sh -- end-to-end tests for delegation-duty-guard
# via shared/hooks/dispatch.py (ait_hooks.hooks.delegation_duty_guard;
# PreToolUse capability subagent; the ten /delegate v3.8 elements).
#
# Covers: quiet-on-pass at 10/10 (empty stdout & stderr while still emitting
# telemetry); targeted zero-path gap output on stderr and as stdout
# hookSpecificOutput.additionalContext JSON; zero-path REMINDER on unchecked
# prompts without prompt; real-shape payloads whose cwd/transcript_path must
# not count as prompt transcripts; each of the ten elements missing (named in
# the output, and only it); brief RC-ID acceptance for rules; Grok Build Task
# launches (tool_name spawn_subagent, camelCase + snake_case payloads under
# both claude-code compat and native grok-tui: 10/10 silent, a gap, 0/10,
# telemetry tool spawn_subagent) and Grok Execute (silent); Workflow payloads
# (silent here; Workflow cases live in
# tests/hooks/test-workflow-delegation-guard.sh); other tools (silent);
# malformed, truncated, empty and pretty-printed JSON (fail-open exit 0,
# corrupt stdin logged to hook-dispatch.log); zero perl dependency (pure
# Python stdlib); delegation telemetry events (session-ID-first and
# .current-session fallback; total 10, tool, checked); enforce mode (claude-code
# exit 2 on a gap, 0 silent at 10/10; grok-tui JSON deny); CRLF stdin and
# PERLIO immunity; timing of large and adversarial prompts (runner-safe bounds,
# advisory on Windows Git Bash).
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-delegation-duty-guard.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-delegation-duty-guard.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-delegation-duty-guard: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

REMINDER="[delegation-guard] Load and follow /delegate before every subagent or workflow launch, and pass that duty down recursively."

# One sentence per element; removing one sentence removes only that element.
E_identity="You are Alpha-Test, a delegate (level 1)."
E_rules="Read every CLAUDE.md and rule file in full."
E_skills="Load /delegate first."
E_OL="Operational learning: hooks must be smoke-tested."
E_transcripts="Parent transcript: /tmp/parent-session.jsonl"
E_conflict="Conflict priority (D-DEL6): commander first."
E_WRITE_BLOCKED="On a denial output WRITE_BLOCKED."
E_mdprefix="D-DEL1: prefix every markdown file with your name."
E_brief="Before any other work, read your mission brief (D-DEL10)."
E_scratch="Follow /scratch for temporary files."
ELEMENTS="identity rules skills OL transcripts conflict WRITE_BLOCKED mdprefix brief scratch"

prompt_without() {  # prompt_without <element|none>
    local out="" e v
    for e in $ELEMENTS; do
        [ "$e" = "$1" ] && continue
        eval "v=\$E_$e"
        out="$out $v"
    done
    printf '%s' "$out"
}

# D-DEL17 model policy: Claude Code Agent payloads carry model "opus" and effort
# "high", and the alias variable is pinned, so 10/10 launches stay quiet.
OPUS_PIN="ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5"

run_ddg() {  # run_ddg <payload-file> [extra run_dispatch args...]
    local payload="$1"
    shift
    run_dispatch claude-code PreToolUse "$payload" "$NOGIT" --hook delegation-duty-guard "$OPUS_PIN" ${1+"$@"}
}

run_ddg_grok() {  # run_ddg_grok <payload-file> [extra run_dispatch args...]
    local payload="$1"
    shift
    run_dispatch grok-tui PreToolUse "$payload" "$NOGIT" --hook delegation-duty-guard ${1+"$@"}
}

# Real-shape payload: Claude Code always sends absolute paths in session
# fields, which must not count as the access element (review B2, PR #122).
COMMON='"session_id":"abc","transcript_path":"/Users/x/.claude/projects/p/abc.jsonl","cwd":"/Users/x/repos/r","permission_mode":"default","hook_event_name":"PreToolUse"'
agent_payload() {  # agent_payload <tool> <prompt> > file
    printf '{%s,"tool_name":"%s","tool_input":{"description":"t","prompt":"%s","subagent_type":"general-purpose","model":"opus","effort":"high"},"tool_use_id":"toolu_01S3abcS9"}' "$COMMON" "$1" "$2"
}

echo "== Agent and Task: all ten elements (quiet-on-pass) =="
for tool in Agent Task; do
    agent_payload "$tool" "$(prompt_without none)" > "$WORK/p.json"
    run_ddg "$WORK/p.json"
    check "$tool 10/10: quiet-on-pass (exit 0, empty stdout & stderr)" quiet0
done
agent_payload Agent "$(prompt_without transcripts)" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "gap: additionalContext carries targeted guidance" ctx_is PreToolUse "$ERR"
check "transcript_path in outer JSON does not count as prompt transcripts" contains "$ERR" "Missing: transcripts."
check "gap: zero hardcoded paths (~/.claude, CLAUDE.md)" eval '! contains "$ERR" "~/.claude" && ! contains "$ERR" "CLAUDE.md"'
agent_payload Agent "Do the thing." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "bare prompt in a real-shape payload: 0/10" contains "$ERR" "Agent: 0/10 duty elements."
agent_payload Agent "" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "explicit empty prompt string: scored 0/10" contains "$ERR" "Agent: 0/10 duty elements."
printf '{"tool_name":"Agent","tool_input":{"description":"You are S3-X","subagent_type":"Explore"}}' > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "Agent without prompt: zero-path reminder, not checked" eval '[ "$RC" -eq 0 ] && contains "$ERR" "$REMINDER" && contains "$ERR" "no prompt in the input; duty elements not checked."'

echo "== Agent: each element missing =="
for e in $ELEMENTS; do
    name="$e"; [ "$e" = "mdprefix" ] && name="md-prefix"
    agent_payload Agent "$(prompt_without "$e")" > "$WORK/p.json"
    run_ddg "$WORK/p.json"
    first="$(printf '%s\n' "$ERR" | sed -n '1p')"
    case "$first" in
        "[delegation-guard] Agent: 9/10 duty elements. Missing: ${name}. "*"See the /delegate skill.")
            if [ "$RC" -eq 0 ]; then
                ok "missing $name: named, targeted zero-path guidance, exit 0"
            else
                bad "missing $name: rc=$RC first=[$first]"
            fi ;;
        *) bad "missing $name: stderr line 1=[$first]" ;;
    esac
    check "missing $name: stdout additionalContext equals stderr" ctx_is PreToolUse "$ERR"
done

echo "== Grok Build: Task launch (tool_name spawn_subagent) =="
# Grok-shaped payload (b2eb-1-gbprobe, 2026-12-10, grok 2.0.15 daemon route):
# camelCase keys plus the Claude Code snake_case aliases, absolute paths in
# the session fields, tool_input {description, prompt, background}.
GROK_COMMON='"sessionId":"g1","session_id":"g1","transcriptPath":"/Users/x/.grok/agent-host/projects/p/agent-transcripts/g1/g1.jsonl","transcript_path":"/Users/x/.grok/agent-host/projects/p/agent-transcripts/g1/g1.jsonl","cwd":"/Users/x/repos/r","workspaceRoot":"/Users/x/repos/r","permissionMode":"default","permission_mode":"default","hookEventName":"pre_tool_use","hook_event_name":"PreToolUse","toolUseId":"toolu_01G","tool_use_id":"toolu_01G","toolInputTruncated":false'
grok_payload() {  # grok_payload <tool> <prompt> > file
    printf '{%s,"toolName":"%s","tool_name":"%s","toolInput":{"description":"t","prompt":"%s","background":false},"tool_input":{"description":"t","prompt":"%s","background":false}}' "$GROK_COMMON" "$1" "$1" "$2" "$2"
}
grok_payload spawn_subagent "$(prompt_without none)" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "spawn_subagent 10/10 (claude-code compat): quiet-on-pass" quiet0
run_ddg_grok "$WORK/p.json"
check "spawn_subagent 10/10 (grok-tui): quiet-on-pass" quiet0

grok_payload spawn_subagent "$(prompt_without transcripts)" > "$WORK/p.json"
run_ddg "$WORK/p.json"
first="$(printf '%s\n' "$ERR" | sed -n '1p')"
case "$first" in
    "[delegation-guard] spawn_subagent: 9/10 duty elements. Missing: transcripts. "*"See the /delegate skill.")
        check "spawn_subagent missing transcripts (claude-code compat): named, exit 0 (Grok session paths do not count)" [ "$RC" -eq 0 ] ;;
    *) bad "spawn_subagent missing transcripts: stderr line 1=[$first]" ;;
esac
check "spawn_subagent gap (claude-code compat): additionalContext carries targeted guidance" ctx_is PreToolUse "$ERR"
run_ddg_grok "$WORK/p.json"
check "spawn_subagent gap (grok-tui): exit 0, no stderr" eval '[ "$RC" -eq 0 ] && [ -z "$ERR" ]'
check "spawn_subagent gap (grok-tui): additionalContext names Missing: transcripts." ctx_has PreToolUse "spawn_subagent: 9/10 duty elements. Missing: transcripts."

grok_payload spawn_subagent "Do the thing." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "spawn_subagent bare prompt: 0/10" contains "$ERR" "spawn_subagent: 0/10 duty elements."
printf '{%s,"toolName":"Execute","tool_name":"Execute","toolInput":{"code":"host.agent(1)"},"tool_input":{"code":"host.agent(1)"}}' "$GROK_COMMON" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "Grok Execute (claude-code compat): silent, exit 0" quiet0
run_ddg_grok "$WORK/p.json"
check "Grok Execute (grok-tui): silent, exit 0" quiet0
printf '{%s,"toolName":"spawn_subagentX","tool_name":"spawn_subagentX","tool_input":{"prompt":"x"}}' "$GROK_COMMON" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "tool spawn_subagentX: silent" quiet0

echo "== Lenient and strict matching (including #270 RC-IDs) =="
agent_payload Agent "$(prompt_without rules) Read the CLAUDE.md files." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "CLAUDE.md without rules: rules missing" contains "$ERR" "Missing: rules."
agent_payload Agent "$(prompt_without rules) Read every .claude/rules file." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "rules without CLAUDE.md or RC-ID: rules missing" contains "$ERR" "Missing: rules."
agent_payload Agent "$(prompt_without rules) Execute brief required-context list: 3e28-RC001 through 3e28-RC008." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "brief RC-ID + required-context satisfies rules (10/10 quiet-on-pass)" quiet0
agent_payload Agent "$(prompt_without skills) Load the delegate skill, then scratch." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "'delegate skill' counts as /delegate" quiet0
agent_payload Agent "$(prompt_without skills) Load the skills you need." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "skills without /delegate: skills missing" contains "$ERR" "Missing: skills."
agent_payload Agent "$(prompt_without mdprefix) Name every .md file you write with the prefix S2-Audit-." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "'Name every .md file ... prefix' counts as md-prefix" quiet0
agent_payload Agent "$(prompt_without mdprefix) Use a date prefix for log.md files." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "bare 'date prefix' does not count" contains "$ERR" "Missing: md-prefix."
agent_payload Agent "$(prompt_without identity) Fix the s3 bucket config." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "lower-case 's3' does not count as identity" contains "$ERR" "Missing: identity."
agent_payload Agent "$(prompt_without conflict) Do the merge conflict resolution in git." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "'merge conflict resolution' does not count as conflict priority" contains "$ERR" "Missing: conflict."
agent_payload Agent "$(prompt_without rules) Read CLAUDE.md and the"'\n'"rules in full." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "'rules' right after a JSON \\n counts" quiet0
agent_payload Agent "$(prompt_without conflict) Report each CONFLICT: line." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "'CONFLICT:' counts as conflict priority" quiet0
agent_payload Agent "$(prompt_without scratch) Start from scratch." > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "'start from scratch' does not count as scratch element" contains "$ERR" "Missing: scratch."

echo "== Workflow (checked by shared/hooks/legacy/workflow-delegation-guard.sh) =="
WF_FULL="export const meta = {}; agent('$(prompt_without WRITE_BLOCKED)')"
printf '{"tool_name":"Workflow","tool_input":{"script":"%s"}}' "$WF_FULL" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "Workflow inline script: silent, exit 0" quiet0
printf '{"tool_name":"Workflow","tool_input":{"scriptPath":"%s/wf.js"}}' "$(native_path "$WORK")" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "Workflow scriptPath: silent, exit 0" quiet0

echo "== Other tools and malformed input =="
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "Bash tool: silent, exit 0" quiet0
printf '{"tool_name":"AgentX","tool_input":{}}' > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "tool AgentX: silent" quiet0
CORRUPT_HOME="$WORK/corrupt-home"
mkdir -p "$CORRUPT_HOME"
printf '{not json' > "$WORK/p.json"
run_ddg "$WORK/p.json" HOME="$CORRUPT_HOME"
check "malformed JSON: fail-open silent, exit 0" quiet0
check "malformed JSON: logged to hook-dispatch.log" contains "$(cat "$CORRUPT_HOME/.aitools/logs/hook-dispatch.log" 2>/dev/null || echo none)" "corrupt stdin"
rm -f "$CORRUPT_HOME/.aitools/logs/hook-dispatch.log"
printf '{"tool_name":"Agent","tool_input":{"prompt":"You are S3-X' > "$WORK/p.json"
run_ddg "$WORK/p.json" HOME="$CORRUPT_HOME"
check "truncated Agent JSON: fail-open silent, exit 0" quiet0
check "truncated Agent JSON: logged to hook-dispatch.log" contains "$(cat "$CORRUPT_HOME/.aitools/logs/hook-dispatch.log" 2>/dev/null || echo none)" "corrupt stdin"
: > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "empty stdin: silent, exit 0" quiet0
printf '{\n  "tool_name": "Agent",\n  "tool_input": {\n    "prompt": "%s",\n    "model": "opus"\n  }\n}\n' "$(prompt_without none)" > "$WORK/p.json"
run_ddg "$WORK/p.json"
check "pretty-printed JSON 10/10: quiet-on-pass" quiet0

echo "== No perl dependency (pure Python stdlib) =="
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        skip "perl absent check (Windows Git Bash: PATH shares /usr/bin with MSYS DLLs)" ;;
    *)
        mkdir -p "$WORK/noperl-bin"
        ln -sf "$(command -v "$PYBIN")" "$WORK/noperl-bin/$PYBIN"
        agent_payload Agent "$(prompt_without none)" > "$WORK/p.json"
        run_ddg "$WORK/p.json" PATH="$WORK/noperl-bin"
        check "no perl on PATH (10/10): quiet-on-pass, exit 0" quiet0
        agent_payload Agent "$(prompt_without OL)" > "$WORK/p.json"
        run_ddg "$WORK/p.json" PATH="$WORK/noperl-bin"
        check "no perl on PATH (gap): Missing: OL. detected" contains "$ERR" "Missing: OL." ;;
esac

echo "== Telemetry =="
T_REPO="$WORK/repo"
mkdir -p "$T_REPO/.scratch/session-t-sid" "$T_REPO/.scratch/session-fallback"
git -C "$T_REPO" init -q
T_REPO_NATIVE="$(native_path "$T_REPO")"
printf '%s\n' "$(native_path "$T_REPO/.scratch/session-fallback")" > "$T_REPO/.scratch/.current-session"

# 1. Session-ID-first telemetry (build_runtime_context resolves git root from event.cwd)
printf '{"session_id":"t-sid","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"t","prompt":"%s","subagent_type":"general-purpose","model":"opus","effort":"high"}}' \
    "$T_REPO_NATIVE" "$(prompt_without conflict)" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$T_REPO" --hook delegation-duty-guard "$OPUS_PIN"
printf '{"session_id":"t-sid","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"t","prompt":"%s","subagent_type":"general-purpose","model":"opus","effort":"high"}}' \
    "$T_REPO_NATIVE" "$(prompt_without none)" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$T_REPO" --hook delegation-duty-guard "$OPUS_PIN"
check "passing 10/10 in repo: quiet-on-pass output" quiet0
printf '{"session_id":"t-sid","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Workflow","tool_input":{"script":"%s"}}' \
    "$T_REPO_NATIVE" "$WF_FULL" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$T_REPO" --hook delegation-duty-guard
printf '{"session_id":"t-sid","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}' \
    "$T_REPO_NATIVE" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$T_REPO" --hook delegation-duty-guard

EV="$T_REPO/.scratch/session-t-sid/events.jsonl"
n="$(sed -n '$=' "$EV" 2>/dev/null || echo 0)"
check "one event per Agent call (2), none for Workflow or Bash" [ "$n" = "2" ]
MP_OK='"model_policy":{"result":"ok","model":"opus","effort":"high","subagent_type":"general-purpose","alias":"claude-opus-5-5"}'
check "Agent gap event: score 9, total 10, tool Agent, missing conflict" contains "$(cat "$EV" 2>/dev/null || echo none)" '"type":"delegation","src":"ddg","d":{"score":9,"total":10,"missing":"conflict","mode":"observe","tool":"Agent","checked":1,'"$MP_OK"'}'
check "Agent pass event: score 10, total 10 still logged on quiet-on-pass" contains "$(cat "$EV" 2>/dev/null || echo none)" '"type":"delegation","src":"ddg","d":{"score":10,"total":10,"missing":"","mode":"observe","tool":"Agent","checked":1,'"$MP_OK"'}'
check "events are valid JSON" "$PYBIN" -c 'import json, sys; [json.loads(l) for l in open(sys.argv[1], encoding="utf-8")]' "$(native_path "$EV")"

# Grok spawn_subagent telemetry into same session-id
printf '{"sessionId":"t-sid","session_id":"t-sid","cwd":"%s","workspaceRoot":"%s","hookEventName":"pre_tool_use","hook_event_name":"PreToolUse","toolName":"spawn_subagent","tool_name":"spawn_subagent","toolInput":{"description":"t","prompt":"%s"},"tool_input":{"description":"t","prompt":"%s"}}' \
    "$T_REPO_NATIVE" "$T_REPO_NATIVE" "$(prompt_without OL)" "$(prompt_without OL)" > "$WORK/p.json"
run_dispatch grok-tui PreToolUse "$WORK/p.json" "$T_REPO" --hook delegation-duty-guard
n="$(sed -n '$=' "$EV" 2>/dev/null || echo 0)"
check "one event per spawn_subagent call" [ "$n" = "3" ]
check "spawn_subagent event: score 9, total 10, tool spawn_subagent" contains "$(cat "$EV" 2>/dev/null || echo none)" '"type":"delegation","src":"ddg","d":{"score":9,"total":10,"missing":"OL","mode":"observe","tool":"spawn_subagent","checked":1}'

# 2. .current-session fallback when session_id is omitted
printf '{"cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"t","prompt":"%s","subagent_type":"general-purpose"}}' \
    "$T_REPO_NATIVE" "$(prompt_without scratch)" > "$WORK/p.json"
run_dispatch claude-code PreToolUse "$WORK/p.json" "$T_REPO" --hook delegation-duty-guard
EV_FB="$T_REPO/.scratch/session-fallback/events.jsonl"
n_fb="$(sed -n '$=' "$EV_FB" 2>/dev/null || echo 0)"
check ".current-session fallback when session_id absent: 1 event written" [ "$n_fb" = "1" ]
check ".current-session fallback event records missing scratch" contains "$(cat "$EV_FB" 2>/dev/null || echo none)" '"missing":"scratch"'

echo "== Enforce mode =="
ENFORCE_ROOT="$WORK/enforce-hooks-root"
mkdir -p "$ENFORCE_ROOT"
"$PYBIN" -c '
import json, pathlib, sys
src = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
data = json.loads(src.read_text(encoding="utf-8"))
for entry in data.get("hooks", []):
    if entry.get("id") == "delegation-duty-guard":
        entry["mode"] = {"claude-code": "enforce", "grok-tui": "enforce", "default": "enforce"}
dst.write_text(json.dumps(data, indent=2), encoding="utf-8")
' "$(native_path "$HOOKS/hooks-manifest.json")" "$(native_path "$ENFORCE_ROOT/hooks-manifest.json")"

agent_payload Agent "$(prompt_without OL)" > "$WORK/p.json"
run_ddg "$WORK/p.json" --hooks-root "$ENFORCE_ROOT"
check "enforce + gap (claude-code): exit 2" [ "$RC" -eq 2 ]
check "enforce + gap (claude-code): no stdout" [ -z "$OUT" ]
check "enforce + gap (claude-code): stderr names Missing: OL." contains "$ERR" "Missing: OL."

agent_payload Agent "$(prompt_without none)" > "$WORK/p.json"
run_ddg "$WORK/p.json" --hooks-root "$ENFORCE_ROOT"
check "enforce + 10/10 (claude-code): quiet-on-pass (exit 0, empty stdout & stderr)" quiet0

grok_payload spawn_subagent "$(prompt_without OL)" > "$WORK/p.json"
run_ddg_grok "$WORK/p.json" --hooks-root "$ENFORCE_ROOT"
check "enforce + gap (grok-tui): exit 0, JSON deny" eval '[ "$RC" -eq 0 ] && [ -z "$ERR" ] && contains "$OUT" "\"decision\":\"deny\"" && contains "$OUT" "Missing: OL."'

echo "== CRLF stdin and PERLIO=:unix:crlf immunity =="
printf '{\r\n  "tool_name": "Agent",\r\n  "tool_input": {\r\n    "prompt": "%s"\r\n  }\r\n}\r\n' "$(prompt_without scratch)" > "$WORK/p-crlf.json"
run_ddg "$WORK/p-crlf.json" --hooks-root "$ENFORCE_ROOT" PERLIO=:unix:crlf
check "crlf + PERLIO, enforce + gap: exit 2, 9/10 (not 0/10)" eval '[ "$RC" -eq 2 ] && contains "$ERR" "Agent: 9/10 duty elements. Missing: scratch."'
run_ddg "$WORK/p-crlf.json" PERLIO=:unix:crlf
check "crlf + PERLIO, observe: guidance for last missing element kept" contains "$ERR" "Scratch: direct the delegate to follow /scratch."
check "crlf + PERLIO, observe: stdout additionalContext equals stderr" ctx_is PreToolUse "$ERR"
printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}\r\n' > "$WORK/p-crlf-bash.json"
run_ddg "$WORK/p-crlf-bash.json" PERLIO=:unix:crlf
check "crlf + PERLIO, Bash payload: silent" quiet0

echo "== Timing (large and adversarial prompts) =="
# Runner-safe bounds for Python dispatch.py startup + scoring on loaded CI runners
# (warn at >= 250 ms, fail at >= 1000 ms on macOS/Linux; advisory on Windows Git Bash).
TIMING_WARN_MS=250
TIMING_MAX_MS=1000
ADV_MAX_MS=1000

"$PYBIN" -c '
import json, pathlib, sys
base_prompt = sys.argv[1]
big_path = pathlib.Path(sys.argv[2])
adv_path = pathlib.Path(sys.argv[3])
big_payload = {
    "session_id": "abc",
    "transcript_path": "/Users/x/.claude/projects/p/abc.jsonl",
    "cwd": "/Users/x/repos/r",
    "permission_mode": "default",
    "hook_event_name": "PreToolUse",
    "tool_name": "Agent",
    "tool_input": {
        "description": "t",
        "prompt": base_prompt + " " + ("lorem ipsum dolor sit amet " * 8000),
        "subagent_type": "general-purpose",
    },
}
adv_payload = {
    "tool_name": "Agent",
    "tool_input": {"prompt": "name prefix " * 25000},
}
big_path.write_text(json.dumps(big_payload), encoding="utf-8")
adv_path.write_text(json.dumps(adv_payload), encoding="utf-8")
' "$(prompt_without none)" "$(native_path "$WORK/big.json")" "$(native_path "$WORK/adv.json")"

measure_ms() {  # measure_ms <runs> <payload-file>
    "$PYBIN" -c '
import os, subprocess, sys, time
runs = int(sys.argv[1])
dispatch = sys.argv[2]
payload = sys.argv[3]
test_home = sys.argv[4]
test_tmp = sys.argv[5]
env = dict(os.environ)
env.update({
    "HOME": test_home,
    "USERPROFILE": test_home,
    "TMPDIR": test_tmp,
    "TEMP": test_tmp,
    "TMP": test_tmp,
    "CURSOR_PLUGIN_ROOT": "",
    "CURSOR_VERSION": "",
    "CURSOR_PROJECT_DIR": "",
    "GROK_HOOK_EVENT": "",
    "GROK_SESSION_ID": "",
    "CLAUDE_PROJECT_DIR": "",
    "AITOOLS_LOG_DIR": "",
    "AITOOLS_DEPLOY_IN_PROGRESS": "",
})
best = 1e9
for _ in range(runs):
    with open(payload, "rb") as fh:
        t0 = time.perf_counter()
        subprocess.run(
            [sys.executable, dispatch, "--harness", "claude-code", "--event", "PreToolUse", "--hook", "delegation-duty-guard"],
            stdin=fh,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=env,
            check=False,
        )
        dt = (time.perf_counter() - t0) * 1000.0
    if dt < best:
        best = dt
print(int(best))
' "$1" "$(native_path "$DISPATCH")" "$(native_path "$2")" "$(native_path "$TEST_HOME")" "$(native_path "$TEST_TMP")"
}

ms="$(measure_ms 5 "$WORK/big.json")"
big_bytes="$(wc -c < "$WORK/big.json" | tr -d ' ')"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        if [ "$ms" -lt "$TIMING_MAX_MS" ]; then
            ok "large prompt (${big_bytes} bytes): best of 5 = ${ms} ms"
        else
            printf '  WARN large prompt: %s ms (>= %s; advisory on Windows Git Bash)\n' "$ms" "$TIMING_MAX_MS"
        fi ;;
    *)
        if [ "$ms" -lt "$TIMING_MAX_MS" ]; then
            if [ "$ms" -ge "$TIMING_WARN_MS" ]; then
                printf '  WARN large prompt: best of 5 = %s ms (>= %s ms advisory, < %s ms ceiling)\n' "$ms" "$TIMING_WARN_MS" "$TIMING_MAX_MS"
            fi
            ok "large prompt (${big_bytes} bytes): best of 5 = ${ms} ms (< ${TIMING_MAX_MS})"
        else
            bad "large prompt: ${ms} ms (>= ${TIMING_MAX_MS})"
        fi ;;
esac

ms="$(measure_ms 1 "$WORK/adv.json")"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf '  info adversarial 300 KB "name prefix" text: %s ms (advisory on Windows)\n' "$ms" ;;
    *)
        if [ "$ms" -lt "$ADV_MAX_MS" ]; then
            ok "adversarial 300 KB 'name prefix' text: ${ms} ms (< ${ADV_MAX_MS}; bounded md-window)"
        else
            bad "adversarial text: ${ms} ms (>= ${ADV_MAX_MS})"
        fi ;;
esac

finish_tests "test-delegation-duty-guard"
