#!/usr/bin/env bash
# test-workflow-delegation-guard.sh -- tests for shared/hooks/legacy/workflow-delegation-guard.sh
# (PreToolUse, matcher Workflow; one eight-element score per agent() prompt).
#
# Covers (spec S3-Hook2-spec.md v1.0 section 10): smoke (Bash and Agent
# payloads silent); violation (per-agent output, elements split across two
# prompts are not pooled); string literal; template with a const;
# concatenation; const reference and chain; a shared COMMON const; nested
# template in ${}; agent( inside comments and strings (not counted); .agent(,
# ?.agent( and function agent( (not counted); a regex literal containing a
# backtick; division is not a regex; map lambda with ${l.k}; a runtime ${...}
# adds no element; unresolved arguments (call, member access, cycle);
# scriptPath (absolute, relative to cwd, missing, over 512 KB, none); malformed
# scripts (fallback to one whole-script score); no agent( (fallback); stdout
# parses as JSON and equals stderr; the 4,000-character context cap;
# telemetry (one event per prompt, fallback and none events); enforce mode;
# perl absent; scoring parity against ait_hooks/lib/delegation_scorer.py and
# end-to-end dispatch via shared/hooks/dispatch.py;
# the real fixtures of session 10cf255a-c with their per-agent counts; timing
# (500 KB, best of 5, < 100 ms on macOS; advisory on Linux and Windows Git Bash).
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Also (fix batch, review of PR #135): a Strawberry-style PERLIO=:unix:crlf
# layer (enforce still exits 2, Bash stays silent, last guidance kept); a
# nested "script" decoy in tool_input; no agent( call = nothing to check
# (spec v1.1); resolution and scoring budgets; a CRLF backslash line
# continuation; the "why" telemetry field. Without python3 the JSON checks
# are SKIPs (counted), and timing WARNs are counted.
# Also (mission b2eb-6-execguard, 2026-12-10): Grok Build Execute payloads
# (tool_name Execute, tool_input.code, camelCase copies of every key, as
# measured by b2eb-1-gbprobe): host.agent( call sites scored like agent(
# (string, template, constant, concatenation, labels, unresolved, fallback);
# cells with no call site, or host.agent( only in comments, strings or
# member chains, are silent with no event; only the snake tool_input is
# read; the real probe payload (fixtures/workflow/execute-gbprobe-t3.json);
# a Workflow script's host.agent( is not counted; Execute telemetry
# (tool Execute), enforce, perl absent; timing of a 50 KB cell.
# Usage: bash tests/hooks/test-workflow-delegation-guard.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-workflow-delegation-guard.sh

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$REPO/shared/hooks/legacy/workflow-delegation-guard.sh"
DISPATCH="$REPO/shared/hooks/dispatch.py"
SCORER="$REPO/shared/hooks/ait_hooks/lib/delegation_scorer.py"
FX="$REPO/tests/hooks/fixtures/workflow"
WORK="$(mktemp -d)"
cleanup() { cd /; rm -rf "$WORK"; }
trap cleanup EXIT
TEST_HOME="$WORK/home"
TEST_TMP="$WORK/tmp"
mkdir -p "$TEST_HOME" "$TEST_TMP"
BASH_BIN="${AITOOLS_TEST_BASH:-bash}"
BASH_ABS="$(command -v "$BASH_BIN")"
native_path() {
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -m "$1"
    else
        printf '%s' "$1"
    fi
}
# Run every hook call from a directory outside any git repo, so no real
# session's events.jsonl ever receives test telemetry.
cd "$WORK"

PASS=0
FAIL=0
SKIP=0
WARN=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
skip() { SKIP=$((SKIP + 1)); printf '  SKIP %s\n' "$1"; }
warn() { WARN=$((WARN + 1)); printf '  WARN %s\n' "$1"; }

REMINDER="[workflow-guard] Load and follow /delegate before every Workflow call; every agent() prompt is a delegation prompt, and pass that duty down recursively."

# One sentence per element (no quotes, backticks or ${ inside).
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
    printf '%s' "${out# }"
}
FULL="$(prompt_without none)"

# wf_payload <script file> > payload: a real-shape Workflow payload whose
# tool_input.script is the file's text, JSON-escaped.
COMMON='"session_id":"abc","transcript_path":"/Users/x/.claude/projects/p/abc.jsonl","cwd":"/Users/x/repos/r","permission_mode":"default","hook_event_name":"PreToolUse"'
wf_payload() {
    perl -0777 -e '
        my $s = <STDIN>; $s = "" unless defined $s;
        $s =~ s/([\\"])/\\$1/g; $s =~ s/\n/\\n/g; $s =~ s/\t/\\t/g; $s =~ s/\r/\\r/g;
        $s =~ s/([\x00-\x1f])/sprintf("\\u%04x", ord $1)/ge;
        print "{$ARGV[0],\"tool_name\":\"Workflow\",\"tool_input\":{\"script\":\"$s\"},\"tool_use_id\":\"toolu_01\"}";
    ' "$COMMON" < "$1"
}

OUT=""; ERR=""; RC=0
run_hook() {  # run_hook <payload-file> [hook]  -> RC, ERR (stderr), OUT (stdout)
    local h="${2:-$HOOK}"
    RC=0
    "$BASH_BIN" "$h" < "$1" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
    OUT="$(cat "$WORK/out.txt")"
    ERR="$(cat "$WORK/err.txt")"
}
# run_js <script text>: write it, wrap it, run the hook.
run_js() {
    printf '%s\n' "$1" > "$WORK/s.js"
    wf_payload "$WORK/s.js" > "$WORK/p.json"
    run_hook "$WORK/p.json"
}
has() { case "$ERR" in *"$1"*) return 0 ;; esac; return 1; }
summary() { printf '[workflow-guard] Workflow: %s agent() prompts, %s with all ten, %s unresolved.' "$1" "$2" "$3"; }
is_silent() { [ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ]; }

# ctx_check <name>: stdout is one hookSpecificOutput JSON (Python 3.10+ json.load)
# whose additionalContext equals the stderr text and is at most 4,000
# characters. Without Python 3.10+ the check is a counted SKIP, never a pass.
PYBIN=""
for _py in python3 python; do
    if command -v "$_py" >/dev/null 2>&1; then
        if "$_py" -c "import json, sqlite3, sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)" >/dev/null 2>&1; then
            PYBIN="$_py"
            break
        fi
    fi
done
HAVE_PY=false
if [ -n "$PYBIN" ]; then HAVE_PY=true; fi
ctx_check() {
    if ! $HAVE_PY; then skip "$1 (Python 3.10+ not found)"; return 0; fi
    if ctx_matches; then ok "$1"; else bad "$1: stdout=[$OUT]"; fi
}
ctx_matches() {
    printf '%s' "$OUT" | "$PYBIN" -c 'import json,sys; json.load(sys.stdin)' || return 1
    printf '%s' "$OUT" | "$PYBIN" -c '
import json, sys
h = json.load(sys.stdin)["hookSpecificOutput"]
assert h["hookEventName"] == "PreToolUse"
c = h["additionalContext"]
assert len(c) <= 4000, len(c)
sys.stdout.buffer.write(c.encode("utf-8"))' > "$WORK/ctx.txt" || return 1
    [ "$(cat "$WORK/ctx.txt")" = "$ERR" ]
}

echo "== Smoke: other tools are silent =="
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ] && ok "Bash payload: silent, exit 0" || bad "Bash: rc=$RC [$ERR] [$OUT]"
printf '{%s,"tool_name":"Agent","tool_input":{"description":"t","prompt":"%s"}}' "$COMMON" "$FULL" > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ] && ok "Agent payload: silent, exit 0" || bad "Agent: rc=$RC [$ERR]"
run_hook "$FX/agent-012.json"
[ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ] && ok "real Agent payload (agent-012.json): silent" || bad "agent-012: rc=$RC [$ERR]"
: > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && [ -z "$ERR" ] && ok "empty stdin: silent, exit 0" || bad "empty: rc=$RC [$ERR]"
printf '{not json' > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && [ -z "$ERR" ] && ok "malformed JSON: silent, exit 0" || bad "malformed: rc=$RC [$ERR]"

echo "== Per-agent scoring (ten elements + quiet-on-pass) =="
run_js "agent('$FULL', { label: 'full' })"
is_silent && ok "string literal 10/10: quiet-on-pass (exit 0, empty stdout & stderr)" || bad "string 10/10: rc=$RC [$ERR] [$OUT]"
run_js "const a = await agent('$FULL', { label: 'full' })
const b = await agent('$(prompt_without WRITE_BLOCKED)', { label: 'gap-wb', phase: 'X' })"
has "$(summary 2 1 0)" && has "  gap-wb 9/10 missing WRITE_BLOCKED" && has "WRITE_BLOCKED: require immediate WRITE_BLOCKED" \
    && ! has "~/.claude" && ! has "CLAUDE.md" \
    && ok "violation: per-agent line names the prompt and the element; zero-path guidance" || bad "violation: [$ERR]"
ctx_check "violation: stdout JSON = stderr"
run_js "agent('$E_identity $E_rules $E_skills $E_OL $E_transcripts', { label: 'half-a' })
agent('$E_conflict $E_WRITE_BLOCKED $E_mdprefix $E_brief $E_scratch', { label: 'half-b' })"
has "$(summary 2 0 0)" && has "  half-a 5/10 missing conflict,WRITE_BLOCKED,md-prefix,brief,scratch" && has "  half-b 5/10 missing identity,rules,skills,OL,transcripts" \
    && ok "elements split across two prompts are not pooled (5/10 each)" || bad "split: [$ERR]"
run_js "const ID = 'You are S3-X.'
agent(\`\${ID} $(prompt_without identity)\`, { label: 'tpl' })"
is_silent && ok "template literal with \${CONST}: resolved, 10/10 quiet-on-pass" || bad "template const: rc=$RC [$ERR]"
run_js "agent('$E_identity $E_rules' + \" $E_skills $E_OL $E_transcripts\" + \` $E_conflict $E_WRITE_BLOCKED\` + ('$E_mdprefix' + ' $E_brief $E_scratch'))"
is_silent && ok "concatenation of string, template and parenthesised parts: 10/10 quiet-on-pass" || bad "concat: rc=$RC [$ERR]"
run_js "const A = '$E_identity $E_rules $E_skills $E_transcripts'
let B = A + ' $E_OL $E_conflict'
var P = (B + ' $E_WRITE_BLOCKED') + ' $E_mdprefix $E_brief $E_scratch'
agent(P, { label: 'ref' })"
is_silent && ok "const reference through a chain of three constants: 10/10 quiet-on-pass" || bad "const ref: rc=$RC [$ERR]"
run_js "const R = '/tmp/parent-session.jsonl'
const COMMON = \`
$E_rules $E_skills $E_OL Parent transcript: \${R}. $E_conflict $E_WRITE_BLOCKED $E_mdprefix $E_brief $E_scratch\`
const x = await agent(\`You are S3-One. \${COMMON}\`, { label: 'one' })
const y = await agent(\`You are S3-Two. \${COMMON}\`, { label: 'two' })
const z = await agent(\`Task only. \${COMMON}\`, { label: 'three' })"
has "$(summary 3 2 0)" && has "  three 9/10 missing identity" && ok "shared COMMON const (with \${R} inside): one score per agent" || bad "COMMON: [$ERR]"
run_js "const T = \`x\`
agent(\`\${flag ? \`nested \${T} agent('not counted')\` : \`b\`} $FULL\`, { label: 'nest' })"
is_silent && ok "nested template in \${}: lexed, one prompt, 10/10 quiet-on-pass" || bad "nested: rc=$RC [$ERR]"

echo "== What counts as a call site =="
run_js "// agent('in a line comment')
/* agent('in a block comment') */
const s = 'agent(\"in a string\")'
const d = \"agent('in a double-quoted string')\"
const t = \`agent('in a template')\`
agent('$FULL', { label: 'real' })"
is_silent && ok "agent( inside comments, strings and templates: not counted (10/10 quiet)" || bad "comments/strings: rc=$RC [$ERR]"
run_js "obj.agent('x')
obj?.agent('y')
function agent(p) { return p }
async function agent2() {}
agent('$FULL', { label: 'real' })"
is_silent && ok ".agent(, ?.agent( and function agent(: not counted (10/10 quiet)" || bad "member/function: rc=$RC [$ERR]"
run_js "const re = /\`+/g
const q = (a) / 2 / (b)
const r2 = [/x\\/\`y/, 1]
agent('$FULL', { label: 'after-regex' })"
is_silent && ok "regex literal containing a backtick; division is not a regex (10/10 quiet)" || bad "regex: rc=$RC [$ERR]"
run_js "const lenses = [{ k: 'A' }, { k: 'B' }]
const out = await parallel(lenses.map(l => () => agent(\`You are S3-Lens\${l.k}. $(prompt_without identity)\`, { label: \`lens:\${l.k}\` })))"
is_silent && ok "map lambda with \${l.k}: one static call site, 10/10 quiet" || bad "map lambda: rc=$RC [$ERR]"
run_js "const BRIEF = brief ? brief.details : 'none'
agent(\`\${BRIEF} You are S3-B.\`, { label: 'runtime' })"
has "  runtime 1/10 missing rules,skills,OL,transcripts,conflict,WRITE_BLOCKED,md-prefix,brief,scratch" && ok "runtime \${BRIEF} stays as text and adds no element" || bad "runtime: [$ERR]"
run_js "agent(lens.map(x => x)) "
has "agent@L1 unresolved (member access)" && ok "member access as the argument: unresolved, default label agent@L1" || bad "member: [$ERR]"
run_js "const P = (who) => \`You are \${who}\`

agent(P('Default'), { label: 'probe:default' })
agent(r.prompt, { label: 'read:' + r.key })
const A = B
const B = A
agent(A)
agent()"
has "$(summary 4 0 4)" && has "  probe:default unresolved (call)" && has "  agent@L4 unresolved (member access)" \
    && has "  agent@L7 unresolved (constant cycle at A)" && has "  agent@L8 unresolved (no prompt)" \
    && ok "unresolved: call, member access (non-literal label), const cycle, no argument" || bad "unresolved: [$ERR]"
[ "$RC" -eq 0 ] && ! has "Guidance:" && ok "unresolved only: exit 0, no guidance" || bad "unresolved rc=$RC [$ERR]"
run_js "const A = '$FULL', B = '$FULL'
class K { agent(p) { return p } }
agent(B, { label: 'second-declarator' })"
has "$(summary 2 0 2)" && has "  second-declarator unresolved (identifier B is not a string constant)" && has "agent@L2 unresolved" \
    && ok "documented limits: second declarator and a class method named agent are unresolved" || bad "limits: [$ERR]"
printf "agent('You are S3-X. \\\\\r\n%s', { label: 'crlf' })\r\n" "$(prompt_without identity)" > "$WORK/s.js"
wf_payload "$WORK/s.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "CRLF file with a backslash line continuation in a string: 10/10 quiet" || bad "crlf continuation: rc=$RC [$ERR]"

echo "== Budgets =="
perl -e 'my $p = shift; print "const COMMON = `$p ", "x" x 20000, "`\n"; print "agent(COMMON, { label: \"s$_\" })\n" for 1..500;' "$FULL" > "$WORK/s.js"
wf_payload "$WORK/s.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "20 KB constant at 500 sites: charged once, all 500 scored 10/10 quiet" || bad "budget once: [$(printf '%s\n' "$ERR" | sed -n '2p')]"
perl -e 'my $p = shift; print "const COMMON = `$p ", "x" x 200000, "`\n"; print "agent(COMMON, { label: \"s$_\" })\n" for 1..100;' "$FULL" > "$WORK/s.js"
wf_payload "$WORK/s.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
has "$(summary 100 83 17)" && has "unresolved (scoring budget exceeded)" && ok "200 KB constant at 100 sites: 16 MB scoring budget, the rest unresolved" || bad "scoring budget: [$(printf '%s\n' "$ERR" | sed -n '2,3p')]"

echo "== scriptPath and no script =="
printf "agent('%s', { label: 'file' })\n" "$FULL" > "$WORK/wf-full.js"
printf "agent('%s', { label: 'file-gap' })\n" "$(prompt_without scratch)" > "$WORK/wf-gap.js"
printf '{"tool_name":"Workflow","tool_input":{"scriptPath":"%s"}}' "$WORK/wf-full.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "scriptPath (absolute): file read, 10/10 quiet" || bad "abs scriptPath: rc=$RC [$ERR]"
printf '{"cwd":"%s","tool_name":"Workflow","tool_input":{"scriptPath":"wf-gap.js"}}' "$WORK" > "$WORK/p.json"
run_hook "$WORK/p.json"
has "  file-gap 9/10 missing scratch" && ok "scriptPath relative to cwd: file read, scratch missing" || bad "rel scriptPath: [$ERR]"
printf '{"tool_name":"Workflow","tool_input":{"scriptPath":"%s/nope.js"}}' "$WORK" > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && has "scriptPath missing, unreadable or over 512 KB; duty elements not checked." && ok "missing scriptPath: reminder, not checked" || bad "missing file: [$ERR]"
perl -e 'print "x" x 524289' > "$WORK/wf-big.js"
printf '{"tool_name":"Workflow","tool_input":{"scriptPath":"%s"}}' "$WORK/wf-big.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
has "over 512 KB; duty elements not checked." && ok "scriptPath over 512 KB: not read" || bad "big file: [$ERR]"
printf '{"tool_name":"Workflow","tool_input":{}}' > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && [ "$ERR" = "$REMINDER"$'\n'"[workflow-guard] Workflow: no script or scriptPath in the input; duty elements not checked." ] \
    && ok "no script and no scriptPath: reminder, not checked" || bad "no script: [$ERR]"
ctx_check "not-checked output: stdout JSON = stderr"
printf '{"tool_name":"Workflow","tool_input":{"args":{"script":"agent(\\u0027decoy\\u0027)","n":[1,{"x":"}"}]},"script":"agent(\\u0027%s\\u0027, { label: \\u0027real\\u0027 })"}}' "$FULL" > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "nested args.script decoy before the real script: only top-level key counts (10/10 quiet)" || bad "decoy: rc=$RC [$ERR]"
printf '{"tool_name":"Workflow","tool_input":{"args":{"scriptPath":"/nope.js"},"name":"saved-flow"}}' > "$WORK/p.json"
run_hook "$WORK/p.json"
has "no script or scriptPath in the input" && ok "nested args.scriptPath only (saved workflow by name): not checked" || bad "nested scriptPath: [$ERR]"
run_js "const x = '$FULL'
return x"
[ "$RC" -eq 0 ] && [ "$ERR" = "$REMINDER"$'\n'"[workflow-guard] Workflow: no agent() call in the script; duty elements not checked." ] \
    && ok "no agent( call: nothing to check (spec v1.1), not a fallback" || bad "no agent: [$ERR]"

echo "== Fallback: whole-script score =="
run_js "agent(\`You are S3-X. $E_rules"
has "per-agent() extraction failed (unterminated template); the script was checked as one text: 2/10, missing skills,OL,transcripts,conflict,WRITE_BLOCKED,md-prefix,brief,scratch." \
    && ok "unterminated template: fallback, one score" || bad "unterminated tpl: [$ERR]"
run_js "agent('You are S3-X. $E_rules
')"
has "extraction failed (unterminated string)" && ok "unterminated string: fallback" || bad "unterminated str: [$ERR]"
run_js "/* $FULL
agent('x')"
is_silent && ok "unterminated comment: fallback 10/10 quiet-on-pass" || bad "unterminated comment: rc=$RC [$ERR]"
perl -e 'print "agent(`", "\${`" x 5000, "\n"' > "$WORK/deep.js"
wf_payload "$WORK/deep.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
[ "$RC" -eq 0 ] && has "extraction failed (nesting too deep)" && ok "5000 nested templates: fallback (nesting too deep), exit 0" || bad "deep: rc=$RC [$ERR]"
ctx_check "fallback output: stdout JSON = stderr"

echo "== Context cap =="
: > "$WORK/many.js"
i=0
while [ "$i" -lt 60 ]; do
    printf "agent('%s', { label: 'gap-%s-%s' })\n" "$(prompt_without OL)" "$i" "$(perl -e 'print "x" x 50')" >> "$WORK/many.js"
    i=$((i + 1))
done
wf_payload "$WORK/many.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
has "$(summary 60 0 0)" && has "  ... and 55 more" && ok "60 gaps: at most 5 listed, then '... and 55 more'" || bad "many: [$ERR]"
ctx_check "additionalContext <= 4000 characters"

echo "== Grok Build Execute (host.agent) =="
# Grok Build sends an Execute call as tool_name Execute with tool_input.code,
# plus camelCase copies of every key, in this key order (b2eb-1-gbprobe
# report section (a), grok 2.0.15, daemon route).
GB_COMMON='"cwd":"/Users/x/repos/r","hookEventName":"pre_tool_use","hook_event_name":"PreToolUse","permissionMode":"default","permission_mode":"default","sessionId":"s1","session_id":"s1","timestamp":"2026-12-10T17:55:55+00:00"'
REMINDER_EX="[workflow-guard] Load and follow /delegate before every Execute cell that calls host.agent(); every host.agent() prompt is a delegation prompt, and pass that duty down recursively."
# ex_payload <code file> [toolInput code file] > payload: tool_input.code is
# the first file's text; toolInput.code the second's (default: the same).
ex_payload() {
    perl -e '
        sub esc { my $s = shift; $s = "" unless defined $s;
            $s =~ s/([\\"])/\\$1/g; $s =~ s/\n/\\n/g; $s =~ s/\t/\\t/g; $s =~ s/\r/\\r/g;
            $s =~ s/([\x00-\x1f])/sprintf("\\u%04x", ord $1)/ge; return $s; }
        sub slurp { open(my $f, "<", $_[0]) or die "$_[0]: $!"; local $/; my $t = <$f>; close($f); return $t; }
        my $s = esc(slurp($ARGV[1]));
        my $c = defined $ARGV[2] ? esc(slurp($ARGV[2])) : $s;
        print "{$ARGV[0],\"toolInput\":{\"code\":\"$c\"},\"toolInputTruncated\":false,\"toolName\":\"Execute\",\"toolUseId\":\"toolu_01\",\"tool_input\":{\"code\":\"$s\"},\"tool_name\":\"Execute\",\"tool_use_id\":\"toolu_01\"}";
    ' "$GB_COMMON" "$@"
}
# run_ex <code>: write it, wrap it as an Execute payload, run the hook.
run_ex() {
    printf '%s\n' "$1" > "$WORK/s.js"
    ex_payload "$WORK/s.js" > "$WORK/p.json"
    run_hook "$WORK/p.json"
}
exsum() { printf '[workflow-guard] Execute: %s host.agent() prompts, %s with all ten, %s unresolved.' "$1" "$2" "$3"; }

run_ex "const h = host.agent(\"$FULL\");
await h.wait();"
is_silent && ok "host.agent(\"<10 elements>\"): quiet-on-pass (exit 0, empty stdout & stderr)" || bad "execute 10/10: rc=$RC [$ERR] [$OUT]"
run_ex "const h = host.agent('$(prompt_without WRITE_BLOCKED)')
const r = await h.wait()"
has "$REMINDER_EX" && has "$(exsum 1 0 0)" && has "  host.agent@L1 9/10 missing WRITE_BLOCKED" && has "WRITE_BLOCKED: require immediate WRITE_BLOCKED" \
    && ok "partial host.agent prompt: default label host.agent@L1, missing element, zero-path guidance" || bad "execute partial: [$ERR]"
ctx_check "Execute gap: stdout is JSON; additionalContext = stderr"
run_ex "const ID = 'You are S3-X.'
const h = host.agent(\`\${ID} $(prompt_without identity)\`)
const P = '$E_identity $E_rules $E_skills $E_OL $E_transcripts'
const h2 = host.agent(P + ' $E_conflict $E_WRITE_BLOCKED $E_mdprefix $E_brief $E_scratch')"
is_silent && ok "template literal with \${CONST}, and a constant + string: both resolved, 10/10 quiet" || bad "execute tpl/const: rc=$RC [$ERR]"
run_ex "const a = host.agent('$FULL')
const b = host.agent('$(prompt_without OL)', { label: 'second' })
await Promise.all([a.wait(), b.wait()])"
has "$(exsum 2 1 0)" && has "  second 9/10 missing OL" && ok "two host.agent calls: two prompts, label: from the options" || bad "execute two: [$ERR]"
run_ex "const h = host . agent('$FULL')
const g = host/* c */.
  agent('$FULL')
agent('$FULL', { label: 'bare' })"
is_silent && ok "whitespace and a comment around the dot; bare agent( in a cell: 10/10 quiet" || bad "execute spacing: rc=$RC [$ERR]"
run_ex "const task = makeTask()
const h = host.agent(task)"
has "$(exsum 1 0 1)" && has "  host.agent@L2 unresolved (identifier task is not a string constant)" && ! has "Guidance:" \
    && ok "host.agent(<runtime value>): unresolved, no guidance" || bad "execute unresolved: [$ERR]"
run_ex "return 1 + 1"
is_silent && ok "Execute with no host.agent (return 1 + 1): silent" || bad "execute no call: rc=$RC [$ERR] [$OUT]"
run_ex "const r = await host.run('git status')
return r.text"
is_silent && ok "Execute with host.run only: silent" || bad "execute host.run: rc=$RC [$ERR]"
run_ex "// host.agent('in a comment')
/* host.agent(\"in a block comment\") */
const s = \"host.agent('in a string')\"
const t = \`host.agent('in a template')\`
return s + t"
is_silent && ok "host.agent( inside comments, strings and templates: silent" || bad "execute comments: rc=$RC [$ERR]"
run_ex "x.host.agent('$FULL')
host?.agent('$FULL')
obj.agent('$FULL')
function agent(p) { return p }"
is_silent && ok "x.host.agent(, host?.agent(, obj.agent( and function agent(: no call site, silent" || bad "execute members: rc=$RC [$ERR]"
run_ex "const s = 'unterminated"
is_silent && ok "unlexable cell without the text agent(: silent (not parsed)" || bad "execute unlexable: rc=$RC [$ERR]"
run_ex "const h = host.agent(\`You are S3-X. $E_rules"
[ "$RC" -eq 0 ] && has "$REMINDER_EX" \
    && has "[workflow-guard] per-host.agent() extraction failed (unterminated template); the Execute code was checked as one text: 2/10, missing skills,OL,transcripts,conflict,WRITE_BLOCKED,md-prefix,brief,scratch." \
    && ok "unterminated template in a delegating cell: whole-text fallback" || bad "execute fallback: [$ERR]"
ctx_check "Execute fallback: stdout JSON = stderr"
printf '{"tool_name":"Execute","tool_input":{}}' > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "Execute with no code key: silent" || bad "execute no code: rc=$RC [$ERR]"
printf '{"tool_name":"Execute","tool_input":{"args":{"code":"host.agent(\\u0027%s\\u0027)"}}}' "$FULL" > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "nested args.code decoy only: silent (only the top-level key counts)" || bad "execute nested code: rc=$RC [$ERR]"
printf 'return 1\n' > "$WORK/s.js"
printf "const h = host.agent('%s')\n" "$(prompt_without OL)" > "$WORK/s2.js"
ex_payload "$WORK/s.js" "$WORK/s2.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
is_silent && ok "camelCase toolInput is not read: a host.agent only there is silent" || bad "execute camel decoy: rc=$RC [$ERR]"
ex_payload "$WORK/s2.js" "$WORK/s.js" > "$WORK/p.json"
run_hook "$WORK/p.json"
has "$(exsum 1 0 0)" && has "missing OL" && ok "snake tool_input.code is read whatever toolInput holds" || bad "execute snake: [$ERR]"
run_hook "$FX/execute-gbprobe-t3.json"
[ "$RC" -eq 0 ] && has "$REMINDER_EX" && has "$(exsum 1 0 0)" \
    && has "  host.agent@L1 1/10 missing rules,skills,OL,transcripts,conflict,WRITE_BLOCKED,md-prefix,brief,scratch" \
    && ok "real Grok Build Execute payload (b2eb-1-gbprobe T3): 1 prompt, 1/10" || bad "execute-gbprobe-t3: rc=$RC [$ERR]"
ctx_check "real Execute payload: stdout JSON = stderr"
run_js "host.agent('$FULL')
agent('$(prompt_without OL)', { label: 'real' })"
has "$(summary 1 0 0)" && has "  real 9/10 missing OL" && ok "Workflow script: host.agent( is a member call, not counted (unchanged)" || bad "workflow host.agent: [$ERR]"
run_js "const h = host.agent('$FULL')"
[ "$ERR" = "$REMINDER"$'\n'"[workflow-guard] Workflow: no agent() call in the script; duty elements not checked." ] \
    && ok "Workflow script with only host.agent(: no agent() call, Workflow reminder (unchanged)" || bad "workflow only host.agent: [$ERR]"

echo "== Telemetry =="
mkdir -p "$WORK/repo/.scratch/session-t"
git -C "$WORK/repo" init -q
printf '%s\n' "$WORK/repo/.scratch/session-t" > "$WORK/repo/.scratch/.current-session"
EV="$WORK/repo/.scratch/session-t/events.jsonl"
printf "agent('%s', { label: 'full' })\nagent('%s', { label: 'gap' })\nagent(mk(1), { label: 'un' })\n" "$FULL" "$(prompt_without conflict)" > "$WORK/t.js"
wf_payload "$WORK/t.js" > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
n="$(sed -n '$=' "$EV" 2>/dev/null || echo 0)"
[ "$n" = "3" ] && ok "one event per agent() prompt (3)" || bad "event count=$n"
grep -q '"type":"delegation","src":"wdg","d":{"score":10,"total":10,"missing":"","mode":"observe","tool":"Workflow","checked":1,"scope":"agent","agent":"full"}' "$EV" \
    && ok "10/10 event: score 10, total 10, scope agent, agent label" || bad "full event: $(sed -n '1p' "$EV")"
grep -q '"d":{"score":9,"total":10,"missing":"conflict","mode":"observe","tool":"Workflow","checked":1,"scope":"agent","agent":"gap"}' "$EV" \
    && ok "gap event: score 9, total 10, missing conflict" || bad "gap event: $(sed -n '2p' "$EV")"
grep -q '"d":{"score":0,"total":10,"missing":"","mode":"observe","tool":"Workflow","checked":0,"scope":"agent","agent":"un","why":"call"}' "$EV" \
    && ok "unresolved event: score 0, total 10, checked 0, why call" || bad "un event: $(sed -n '3p' "$EV")"
# Passing single-agent quiet-on-pass still writes telemetry!
printf "agent('%s', { label: 'quiet-full' })\n" "$FULL" > "$WORK/t.js"
wf_payload "$WORK/t.js" > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" > "$WORK/qout.txt" 2> "$WORK/qerr.txt")
[ ! -s "$WORK/qout.txt" ] && [ ! -s "$WORK/qerr.txt" ] \
    && grep -q '"d":{"score":10,"total":10,"missing":"","mode":"observe","tool":"Workflow","checked":1,"scope":"agent","agent":"quiet-full"}' "$EV" \
    && ok "quiet-on-pass 10/10 still emits telemetry" || bad "quiet-pass telemetry: $(tail -n 1 "$EV")"
printf "agent(\`You are S3-X.\n" > "$WORK/t.js"
wf_payload "$WORK/t.js" > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
printf '{"tool_name":"Workflow","tool_input":{}}' > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
printf "const x = 1\n" > "$WORK/t.js"
wf_payload "$WORK/t.js" > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
n="$(sed -n '$=' "$EV" 2>/dev/null || echo 0)"
[ "$n" = "7" ] && ok "quiet-pass: 1, fallback: 1 event, no script: 1, no agent(: 1, Bash: none" || bad "event count after fallback/none/Bash=$n"
sed -n '5p' "$EV" | grep '"score":1,"total":10,.*"checked":1,"scope":"script","why":"unterminated template"}' >/dev/null && ok "fallback event: scope script, checked 1, why" || bad "fallback event: $(sed -n '5p' "$EV")"
sed -n '6p' "$EV" | grep '"score":0,"total":10,.*"checked":0,"scope":"script","why":"no script or scriptPath in the input"}' >/dev/null && ok "no-script event: checked 0, why" || bad "none event: $(sed -n '6p' "$EV")"
sed -n '7p' "$EV" | grep '"checked":0,"scope":"script","why":"no agent() call in the script"}' >/dev/null && ok "no-agent( event: checked 0, why" || bad "no-agent event: $(sed -n '7p' "$EV")"
if $HAVE_PY; then
    "$PYBIN" -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1])]' "$(native_path "$EV")" && ok "events are valid JSON" || bad "events not valid JSON"
else
    skip "events are valid JSON (Python 3.10+ not found)"
fi

echo "== Enforce mode =="
perl -pe 's/^MODE_WF_DUTY="observe"$/MODE_WF_DUTY="enforce"/' "$HOOK" > "$WORK/enforce.sh"
run_js "agent('$(prompt_without OL)')"
run_hook "$WORK/p.json" "$WORK/enforce.sh"
[ "$RC" -eq 2 ] && [ -z "$OUT" ] && has "missing OL" && ok "enforce + gap: exit 2, stderr only" || bad "enforce gap rc=$RC out=[$OUT]"
run_js "agent('$FULL')"
run_hook "$WORK/p.json" "$WORK/enforce.sh"
is_silent && ok "enforce + 10/10: quiet-on-pass (exit 0)" || bad "enforce full rc=$RC [$ERR] [$OUT]"
run_js "agent(mk())"
run_hook "$WORK/p.json" "$WORK/enforce.sh"
[ "$RC" -eq 0 ] && ok "enforce + unresolved only: exit 0" || bad "enforce unresolved rc=$RC"
run_js "const x = 1"
run_hook "$WORK/p.json" "$WORK/enforce.sh"
[ "$RC" -eq 0 ] && ok "enforce + no agent( call: exit 0 (never blocks)" || bad "enforce no agent rc=$RC"

echo "== Strawberry-style CRLF output layer (PERLIO=:unix:crlf) =="
# run_crlf <payload> [hook]: the hook under a :crlf PerlIO layer, as
# Strawberry Perl defaults to (review N1, PR #135).
run_crlf() {
    local h="${2:-$HOOK}"
    RC=0
    PERLIO=:unix:crlf "$BASH_BIN" "$h" < "$1" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
    OUT="$(cat "$WORK/out.txt")"
    ERR="$(cat "$WORK/err.txt")"
}
run_js "agent('$E_identity $E_rules $E_skills $E_transcripts $E_conflict $E_WRITE_BLOCKED $E_mdprefix $E_brief', { label: 'crlf-gap' })"
run_crlf "$WORK/p.json" "$WORK/enforce.sh"
[ "$RC" -eq 2 ] && has "  crlf-gap 8/10 missing OL,scratch" && ok "crlf layer, enforce copy + gap: exit 2" || bad "crlf enforce: rc=$RC [$ERR]"
run_crlf "$WORK/p.json"
[ "$RC" -eq 0 ] && has "Scratch: direct the delegate to follow /scratch." && ok "crlf layer: guidance for the last missing element (scratch) kept" || bad "crlf guidance: [$ERR]"
printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' > "$WORK/p.json"
run_crlf "$WORK/p.json"
[ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ] && ok "crlf layer, Bash payload: silent" || bad "crlf Bash: rc=$RC [$ERR]"

echo "== perl absent =="
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        skip "perl absent (Windows Git Bash: perl shares /usr/bin with the tools the hook needs)" ;;
    *)
        mkdir -p "$WORK/bin"
        for t in cat date; do ln -sf "$(command -v "$t")" "$WORK/bin/$t"; done
        run_js "agent('$FULL')"
        RC=0
        PATH="$WORK/bin" "$BASH_ABS" "$HOOK" < "$WORK/p.json" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
        ERR="$(cat "$WORK/err.txt")"
        [ "$RC" -eq 0 ] && [ "$ERR" = "$REMINDER"$'\n'"[workflow-guard] perl not found: duty elements not checked." ] && ok "no perl: reminder + not checked, exit 0" || bad "no perl: rc=$RC [$ERR]"
        printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' > "$WORK/p.json"
        RC=0
        PATH="$WORK/bin" "$BASH_ABS" "$HOOK" < "$WORK/p.json" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
        [ "$RC" -eq 0 ] && [ ! -s "$WORK/err.txt" ] && ok "no perl, Bash payload: silent" || bad "no perl Bash: rc=$RC" ;;
esac

echo "== Marked delegation block and scoring parity with delegation_scorer.py =="
# block_of <file>: the lines between the markers (empty when a marker or the
# file is missing).
block_of() {
    [ -f "$1" ] || return 0
    perl -ne 'print if /# --- BEGIN delegation elements block ---/ .. /# --- END delegation elements block ---/' "$1" \
        | perl -ne 'print unless /# --- (BEGIN|END) delegation elements block ---/'
}
block_of "$HOOK" > "$WORK/blk-wdg.txt"
grep -q '"scratch"' "$WORK/blk-wdg.txt" && ok "workflow guard carries the 10-element marked block" || bad "workflow guard: 10-element marked block missing"
[ -f "$SCORER" ] && ok "Python delegation_scorer.py exists" || bad "Python delegation_scorer.py missing ($SCORER)"

if $HAVE_PY; then
    # Verify scoring parity between workflow-delegation-guard.sh and
    # ait_hooks/lib/delegation_scorer.py (score_delegation_prompt) across
    # full 10/10, empty 0/10, RC-ID rules, and all 10 single-element-missing prompts.
    parity_case() {
        local label="$1" prompt_text="$2" wdg_res py_res
        run_js "agent('$prompt_text', { label: 'parity' })"
        if [ "$RC" -ne 0 ]; then
            bad "parity ($label): hook rc=$RC"
            return 0
        fi
        if [ -z "$ERR" ] && [ -z "$OUT" ]; then
            wdg_res="10:"
        else
            wdg_res="$(printf '%s\n' "$ERR" | perl -ne 'if (/^\s*parity\s+(\d+)\/10\s+missing\s+(\S+)/) { $r = "$1:$2"; } END { print $r if defined $r }')"
        fi
        py_res="$("$PYBIN" -c '
import sys
sys.path.insert(0, sys.argv[1])
from ait_hooks.lib.delegation_scorer import score_delegation_prompt
res = score_delegation_prompt(sys.argv[2])
sys.stdout.buffer.write((f"{res.score}:" + ",".join(res.missing)).encode("utf-8"))
' "$(native_path "$REPO/shared/hooks")" "$prompt_text")"
        if [ -n "$wdg_res" ] && [ "$wdg_res" = "$py_res" ]; then
            ok "parity ($label): workflow-guard == delegation_scorer ($py_res)"
        else
            bad "parity ($label): workflow-guard=[$wdg_res] vs delegation_scorer=[$py_res]"
        fi
    }
    parity_case "full-10/10" "$FULL"
    parity_case "empty-0/10" ""
    parity_case "rc-id-rules" "$(prompt_without rules) Always-on: /delegate. Execute brief required-context 3e28-RC001 through 3e28-RC008."
    parity_case "rc-id-no-ctx" "$(prompt_without rules) Reference 3e28-RC001."
    for _el in $ELEMENTS; do
        parity_case "missing-$_el" "$(prompt_without "$_el")"
    done
else
    skip "scoring parity with delegation_scorer.py (Python 3.10+ not found)"
fi

echo "== End-to-end dispatch via shared/hooks/dispatch.py =="
if $HAVE_PY; then
    run_wdg_dispatch() {
        local payload="$1"
        RC=0
        env \
            HOME="$TEST_HOME" \
            USERPROFILE="$(native_path "$TEST_HOME")" \
            TMPDIR="$TEST_TMP" \
            TEMP="$(native_path "$TEST_TMP")" \
            TMP="$(native_path "$TEST_TMP")" \
            CURSOR_PLUGIN_ROOT="" \
            CURSOR_VERSION="" \
            CURSOR_PROJECT_DIR="" \
            GROK_HOOK_EVENT="" \
            GROK_SESSION_ID="" \
            CLAUDE_PROJECT_DIR="" \
            AITOOLS_LOG_DIR="" \
            AITOOLS_DEPLOY_IN_PROGRESS="" \
            "$PYBIN" "$(native_path "$DISPATCH")" --harness claude-code --event PreToolUse --hook workflow-delegation-guard \
            < "$payload" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
        OUT="$(tr -d '\r' < "$WORK/out.txt")"
        ERR="$(tr -d '\r' < "$WORK/err.txt")"
    }
    printf "agent('%s', { label: 'full' })\n" "$FULL" > "$WORK/s.js"
    wf_payload "$WORK/s.js" > "$WORK/p.json"
    run_wdg_dispatch "$WORK/p.json"
    is_silent && ok "dispatch.py E2E (10/10 Workflow): quiet-on-pass (exit 0, silent)" || bad "dispatch E2E full: rc=$RC [$ERR] [$OUT]"

    printf "agent('%s', { label: 'gap-wb' })\n" "$(prompt_without WRITE_BLOCKED)" > "$WORK/s.js"
    wf_payload "$WORK/s.js" > "$WORK/p.json"
    run_wdg_dispatch "$WORK/p.json"
    [ "$RC" -eq 0 ] && has "$(summary 1 0 0)" && has "  gap-wb 9/10 missing WRITE_BLOCKED" && has "WRITE_BLOCKED: require immediate WRITE_BLOCKED" \
        && ok "dispatch.py E2E (9/10 gap, observe): exit 0, gap + guidance" || bad "dispatch E2E gap: rc=$RC [$ERR]"
    ctx_check "dispatch.py E2E (9/10 gap): stdout JSON = stderr"

    printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' > "$WORK/p.json"
    run_wdg_dispatch "$WORK/p.json"
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ] \
        && ok "dispatch.py E2E (Bash payload): silent, exit 0" || bad "dispatch E2E Bash: rc=$RC [$ERR] [$OUT]"
else
    skip "dispatch.py E2E checks (Python 3.10+ not found)"
fi

echo "== Real fixtures (session 10cf255a-c) =="
# <file> <prompts> <all ten> <unresolved>
check_fixture() {
    local f="$1" n="$2" m="$3" u="$4" p
    case "$f" in
        *.js)
            printf '{"tool_name":"Workflow","cwd":"%s","tool_input":{"scriptPath":"%s"}}' "$FX" "$f" > "$WORK/p.json"
            p="$WORK/p.json" ;;
        *) p="$FX/$f" ;;
    esac
    run_hook "$p"
    [ "$RC" -eq 0 ] && has "$(summary "$n" "$m" "$u")" && ok "$f: $n prompts, $m with all ten, $u unresolved" || bad "$f: rc=$RC [$(printf '%s\n' "$ERR" | sed -n '2p')]"
}
check_fixture workflow-001.json 3 0 1
check_fixture workflow-010.json 2 0 2
check_fixture workflow-011.json 1 0 0
check_fixture workflow-045.json 14 0 0
check_fixture workflow-046.json 2 0 2
check_fixture merge-all-prs.js 14 0 0
check_fixture missions-gate-ledger.js 2 0 2
check_fixture nesting-depth-probe.js 1 0 0
check_fixture probe-workflow-nesting.js 2 0 2
# Per-agent scores, read from the telemetry of a temp repo.
fixture_scores() {  # fixture_scores <payload> -> "label=score" list, one line
    : > "$EV"
    (cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$1" >/dev/null 2>&1)
    perl -ne 'print "$2=$1 " if /"score":(\d+),.*"checked":1,"scope":"agent","agent":"([^"]*)"/' "$EV"
}
s045="$(fixture_scores "$FX/workflow-045.json")"
exp045="brief=9 friction:l.k=8 friction:plan=7 friction:review=7 merge:#n=8 verify:#n=7 post:s.k=8 verify:s.k=7 scrub:a.k=8 release:notes=7 release:apply=7 release:cleanup=7 release:verify=7 final=7 "
[ "$s045" = "$exp045" ] && ok "workflow-045 (merge-all-prs): 14 labels scored truthfully on 10-element scale" || bad "045 scores: [$s045]"
s001="$(fixture_scores "$FX/workflow-001.json")"
[ "$s001" = "verify:e2e=2 critic=2 " ] && ok "workflow-001: verify:e2e 2/10, critic 2/10 (read:... prompts unresolved)" || bad "001 scores: [$s001]"
s011="$(fixture_scores "$FX/workflow-011.json")"
[ "$s011" = "Probe-L1 workflow=1 " ] && ok "workflow-011: Probe-L1 1/10" || bad "011 scores: [$s011]"

echo "== Grok Build Execute: telemetry, enforce, perl absent =="
# ex_in_repo <code>: run an Execute payload from the temp repo (telemetry on).
ex_in_repo() {
    printf '%s\n' "$1" > "$WORK/t.js"
    ex_payload "$WORK/t.js" > "$WORK/p.json"
    (cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
}
: > "$EV"
ex_in_repo "const a = host.agent('$FULL')
const b = host.agent('$(prompt_without conflict)', { label: 'gap' })
host.agent(mk(1))"
n="$(sed -n '$=' "$EV" 2>/dev/null || echo 0)"
[ "$n" = "3" ] && ok "Execute: one event per host.agent() call site (3)" || bad "execute event count=$n"
grep -q '"d":{"score":10,"total":10,"missing":"","mode":"observe","tool":"Execute","checked":1,"scope":"agent","agent":"host.agent@L1"}' "$EV" \
    && ok "Execute 10/10 event: tool Execute, default label host.agent@L1" || bad "execute full event: $(sed -n '1p' "$EV")"
grep -q '"d":{"score":9,"total":10,"missing":"conflict","mode":"observe","tool":"Execute","checked":1,"scope":"agent","agent":"gap"}' "$EV" \
    && ok "Execute gap event: score 9, total 10, label from the options" || bad "execute gap event: $(sed -n '2p' "$EV")"
grep -q '"d":{"score":0,"total":10,"missing":"","mode":"observe","tool":"Execute","checked":0,"scope":"agent","agent":"host.agent@L3","why":"call"}' "$EV" \
    && ok "Execute unresolved event: checked 0, why call" || bad "execute un event: $(sed -n '3p' "$EV")"
ex_in_repo "return 1 + 1"
ex_in_repo "// host.agent('x')
return 2"
printf '{"tool_name":"Execute","tool_input":{}}' > "$WORK/p.json"
(cd "$WORK/repo" && "$BASH_BIN" "$HOOK" < "$WORK/p.json" >/dev/null 2>&1)
n="$(sed -n '$=' "$EV" 2>/dev/null || echo 0)"
[ "$n" = "3" ] && ok "silent Execute cells (no call site, comment only, no code): no event" || bad "execute silent events: count=$n"
ex_in_repo "host.agent(\`You are S3-X."
sed -n '4p' "$EV" | grep '"tool":"Execute","checked":1,"scope":"script","why":"unterminated template"}' >/dev/null \
    && ok "Execute fallback event: tool Execute, scope script, why" || bad "execute fallback event: $(sed -n '4p' "$EV")"
if $HAVE_PY; then
    "$PYBIN" -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1])]' "$(native_path "$EV")" && ok "Execute events are valid JSON" || bad "execute events not valid JSON"
else
    skip "Execute events are valid JSON (Python 3.10+ not found)"
fi
run_ex "host.agent('$(prompt_without OL)')"
run_hook "$WORK/p.json" "$WORK/enforce.sh"
[ "$RC" -eq 2 ] && [ -z "$OUT" ] && has "  host.agent@L1 9/10 missing OL" && ok "enforce + Execute gap: exit 2, stderr only" || bad "execute enforce gap rc=$RC out=[$OUT]"
run_ex "return 1 + 1"
run_hook "$WORK/p.json" "$WORK/enforce.sh"
is_silent && ok "enforce + Execute with no call site: silent, exit 0" || bad "execute enforce silent rc=$RC [$ERR]"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        skip "Execute, perl absent (Windows Git Bash: perl shares /usr/bin with the tools the hook needs)" ;;
    *)
        mkdir -p "$WORK/bin"
        for t in cat date; do ln -sf "$(command -v "$t")" "$WORK/bin/$t"; done
        run_ex "const h = host.agent('$FULL')"
        RC=0
        PATH="$WORK/bin" "$BASH_ABS" "$HOOK" < "$WORK/p.json" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
        ERR="$(cat "$WORK/err.txt")"
        [ "$RC" -eq 0 ] && [ "$ERR" = "$REMINDER_EX"$'\n'"[workflow-guard] perl not found: duty elements not checked." ] \
            && ok "no perl, Execute with host.agent(: Execute reminder + not checked" || bad "execute no perl: rc=$RC [$ERR]"
        run_ex "return 1 + 1"
        RC=0
        PATH="$WORK/bin" "$BASH_ABS" "$HOOK" < "$WORK/p.json" > "$WORK/out.txt" 2> "$WORK/err.txt" || RC=$?
        [ "$RC" -eq 0 ] && [ ! -s "$WORK/err.txt" ] && [ ! -s "$WORK/out.txt" ] && ok "no perl, Execute without agent(: silent" || bad "execute no perl silent: rc=$RC" ;;
esac

echo "== Timing (500 KB, best of 5) =="
# best_ms <payload>: best of 5 runs in ms; prints "rc=<n>" instead when any
# run exits with a status other than 0 (a crash must not pass as fast).
best_ms() {
    perl -MTime::HiRes=time -e '
        my ($bash, $hook, $in) = @ARGV; my $best = 1e9;
        for (1..5) {
            my $t = time; system("\"$bash\" \"$hook\" < \"$in\" >/dev/null 2>&1");
            my $rc = $? >> 8;
            if ($? != 0) { print "rc=$rc"; exit 0; }
            my $d = (time - $t) * 1000; $best = $d if $d < $best;
        }
        printf "%d", $best;' "$BASH_ABS" "$HOOK" "$1"
}
timing() {  # timing <name> <payload> <expected stderr text|SILENT> [hard limit ms, default 100]
    local ms size hard="${4:-100}"
    run_hook "$2"
    if [ "$3" = "SILENT" ]; then
        if ! is_silent; then bad "$1: expected quiet-on-pass, got rc=$RC [$(printf '%s\n' "$ERR" | sed -n '1p')]"; return 0; fi
    else
        if [ "$RC" -ne 0 ] || ! has "$3"; then bad "$1: output check failed: rc=$RC [$(printf '%s\n' "$ERR" | sed -n '2p')]"; return 0; fi
    fi
    ms="$(best_ms "$2")"
    case "$ms" in rc=*) bad "$1: a timed run exited with $ms"; return 0 ;; esac
    size="$(wc -c < "$2" | tr -d ' ')"
    # The budget (spec v1.1 section 9: 100 ms for a 500 KB script) is hard on
    # macOS; elsewhere it is advisory (Windows process start-up alone can
    # exceed it; Linux CI runners vary). A stress case may pass a higher hard
    # limit: between 100 ms and it, the result is a (counted) WARN.
    case "$(uname -s)" in
        Darwin)
            if [ "$ms" -lt 100 ]; then ok "$1 ($size bytes): best of 5 = ${ms} ms"
            elif [ "$ms" -lt "$hard" ]; then warn "$1: $ms ms (>= 100, < $hard hard limit)"
            else bad "$1: ${ms} ms (>= $hard)"; fi ;;
        *)
            if [ "$ms" -lt 100 ]; then ok "$1 ($size bytes): best of 5 = ${ms} ms"; else warn "$1: $ms ms (>= 100; advisory on $(uname -s))"; fi ;;
    esac
}
perl -e 'local $/; open(my $f, "<", $ARGV[0]) or die; my $s = <$f>; my $o = ""; $o .= $s while length($o) < 512000; $o = substr($o, 0, 520000); $o =~ s/[^\n]*\z//; print $o;' "$FX/merge-all-prs.js" > "$WORK/big.js"
wf_payload "$WORK/big.js" > "$WORK/big.json"
# Stress case (19 merge-all scripts in one): ~80 ms on an M-series Mac, 126 ms
# on the GitHub macOS runner (PR #135 CI); 250 ms catches a 2x regression.
timing "500 KB script, 270 agent() prompts (stress)" "$WORK/big.json" "$(summary 270 0 0)" 250
perl -e 'my $p = shift; print "const COMMON = `$p ", "lorem ipsum dolor sit amet " x 18000, "`\n", "// padding\n" x 2000, "agent(COMMON, { label: q })\n"' "$FULL" > "$WORK/one.js"
wf_payload "$WORK/one.js" > "$WORK/one.json"
timing "500 KB script, one 486 KB prompt" "$WORK/one.json" "SILENT"
# Adversarial: under the 512 KB cap (so the template closes and the prompt is
# scored per agent), with ".md" hits so the bounded md-prefix loop runs.
# 100-107 ms on the GitHub macOS runner (runs 43668923612, 43674468619), so it
# gets the stress case's 250 ms hard limit (RFI fa81-55); the 100 ms budget is
# unchanged: on macOS 100-249 ms is a counted WARN, 250 ms or more FAILs.
perl -e 'print "agent(`", "name prefix x.md " x 28000, "`)\n"' > "$WORK/adv.js"
wf_payload "$WORK/adv.js" > "$WORK/adv.json"
timing "adversarial 476 KB 'name prefix x.md' prompt" "$WORK/adv.json" "$(summary 1 0 0)" 250
# Grok Build Execute: a 50 KB cell with 10 host.agent() calls of ~5 KB each
# (the payload is ~100 KB: Grok Build sends the code in toolInput and in
# tool_input).
perl -e 'my $p = shift; for my $i (1 .. 10) { print "const h$i = host.agent(\"$p ", "lorem ipsum dolor sit amet " x 180, "\", { label: \"t$i\" })\n"; } print "return await Promise.all([h1.wait()])\n";' "$FULL" > "$WORK/ex50.js"
ex_payload "$WORK/ex50.js" > "$WORK/ex50.json"
timing "50 KB Execute cell, 10 host.agent() prompts" "$WORK/ex50.json" "SILENT"

echo
printf 'workflow-delegation-guard: %d passed, %d failed, %d skipped, %d warnings (bash: %s)\n' "$PASS" "$FAIL" "$SKIP" "$WARN" "$("$BASH_BIN" -c 'echo $BASH_VERSION')"
[ "$FAIL" -eq 0 ]
