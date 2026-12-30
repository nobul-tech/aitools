#!/usr/bin/env bash
# test-sh-file-fixup.sh -- end-to-end tests for sh-file-fixup via
# shared/hooks/dispatch.py (ait_hooks.hooks.sh_file_fixup; PostToolUse
# capability file_write: Write|Edit, Grok write|search_replace).
#
# Covers: a .sh with CRLF, mode 644 and git index 100644 is fixed (LF, +x,
# index 100755) and the report reaches Claude as stdout
# hookSpecificOutput.additionalContext (event PostToolUse) equal to the
# stderr text; the hook runs from a cwd outside the file's repo;
# a second run has nothing to fix (no output); a failed git update-index
# (index.lock held) is reported as "fix failed", never as fixed, with
# POSIX shell-quoted (shlex.quote) remediation; corrupt git index fails
# safely without crashing; Grok Build write (tool_input.file_path) and
# search_replace (tool_input.path) payloads are fixed and reported under
# both claude-code compat and native grok-tui; a payload whose only path-like
# key is the top-level transcript_path is silent, and file_path wins over
# path; hook_fire telemetry (src "fixup"); non-.sh, missing file, empty and
# malformed input are silent with exit 0.
# The executable-bit checks are skipped on Windows Git Bash (no POSIX modes).
# Platform: macOS, Linux, Windows Git Bash; bash 3.2 compatible. Safe to re-run.
# Usage: bash tests/hooks/test-sh-file-fixup.sh
#        AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/hooks/test-sh-file-fixup.sh

set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-test-lib.sh"

if [ -z "$PYBIN" ]; then
    printf 'FAIL test-sh-file-fixup: Python 3.10+ with json and sqlite3 is required to run dispatch.py\n' >&2
    exit 1
fi

POSIX_MODES=true
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) POSIX_MODES=false ;; esac

NOGIT_NATIVE="$(native_path "$NOGIT")"

REPOD="$WORK/repo"
mkdir -p "$REPOD"
git -C "$REPOD" init -q
git -C "$REPOD" config user.email t@example.com
git -C "$REPOD" config user.name t
git -C "$REPOD" config core.autocrlf false

payload() {  # payload <file path> > file
    printf '{"session_id":"s1","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"%s","content":"x"},"tool_response":{"success":true}}' \
        "$NOGIT_NATIVE" "$(native_path "$1")"
}

has_cr() {  # exit 0 = no CR byte in file
    "$PYBIN" -c 'import pathlib, sys; sys.exit(1 if b"\r" in pathlib.Path(sys.argv[1]).read_bytes() else 0)' "$(native_path "$1")"
}

run_fixup() {  # run_fixup <payload file> [cwd]
    run_dispatch claude-code PostToolUse "$1" "${2:-$NOGIT}" --hook sh-file-fixup
}

run_fixup_grok() {  # run_fixup_grok <payload file> [cwd]
    run_dispatch grok-tui PostToolUse "$1" "${2:-$NOGIT}" --hook sh-file-fixup
}

echo "== CRLF + 644 + index 100644: fixed, reported to Claude =="
F="$REPOD/a.sh"
printf '#!/usr/bin/env bash\r\necho hi\r\n' > "$F"
chmod 644 "$F"
git -C "$REPOD" add a.sh
git -C "$REPOD" update-index --chmod=-x a.sh
payload "$F" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "exit 0" [ "$RC" -eq 0 ]
check "CRLF removed" has_cr "$F"
if $POSIX_MODES; then
    check "executable on disk" [ -x "$F" ]
    check "stderr names CRLF->LF, +x and git+x" contains "$ERR" "fixed: CRLF->LF +x git+x"
else
    skip "executable on disk (Windows: no POSIX modes)"
    check "stderr names CRLF->LF and git+x" contains "$ERR" "fixed: CRLF->LF git+x"
fi
check "git index is 100755 (cwd outside the repo)" [ "$(git -C "$REPOD" ls-files -s a.sh | cut -c1-6)" = "100755" ]
check "stdout is PostToolUse additionalContext equal to stderr" ctx_is PostToolUse "$ERR"
check "stdout is one line" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" = "1" ]

echo "== second run: nothing to fix =="
run_fixup "$WORK/p.json"
check "exit 0" [ "$RC" -eq 0 ]
check "no stdout" [ -z "$OUT" ]
check "no stderr" [ -z "$ERR" ]

echo "== git update-index fails (index.lock): reported as failed =="
G="$REPOD/b.sh"
printf '#!/usr/bin/env bash\necho b\n' > "$G"
chmod 755 "$G"
git -C "$REPOD" add b.sh
git -C "$REPOD" update-index --chmod=-x b.sh
: > "$REPOD/.git/index.lock"
payload "$G" > "$WORK/p.json"
run_fixup "$WORK/p.json"
rm -f "$REPOD/.git/index.lock"
check "exit 0" [ "$RC" -eq 0 ]
check "stderr says fix failed: git+x" contains "$ERR" "fix failed: git+x"
check "stderr does not claim git+x fixed" eval '! contains "$ERR" "fixed: git+x"'
check "stdout additionalContext equals stderr" ctx_is PostToolUse "$ERR"
check "index still 100644" [ "$(git -C "$REPOD" ls-files -s b.sh | cut -c1-6)" = "100644" ]
check "report quotes git's error (index.lock)" contains "$ERR" "index.lock"
check "report gives the update-index command for the file" contains "$ERR" "update-index --chmod=+x -- b.sh"

echo "== update-index fails for a name with a space and an apostrophe: quoted command =="
Q="$REPOD/it's x.sh"
printf '#!/usr/bin/env bash\necho q\n' > "$Q"
git -C "$REPOD" add "it's x.sh"
git -C "$REPOD" update-index --chmod=-x "it's x.sh"
: > "$REPOD/.git/index.lock"
payload "$Q" > "$WORK/p.json"
run_fixup "$WORK/p.json"
rm -f "$REPOD/.git/index.lock"
check "exit 0" [ "$RC" -eq 0 ]
check "command quotes the name (shlex.quote)" contains "$ERR" "-- 'it'\"'\"'s x.sh'"
check "stdout additionalContext equals stderr" ctx_is PostToolUse "$ERR"

echo "== git ls-files fails (corrupt index): reported, no crash =="
R2="$WORK/repo2"
mkdir -p "$R2"
git -C "$R2" init -q
printf 'echo c\r\n' > "$R2/c.sh"
printf 'not an index' > "$R2/.git/index"
payload "$R2/c.sh" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "exit 0 (corrupt index does not abort the hook)" [ "$RC" -eq 0 ]
check "stderr reports fix failed: git-mode-check" contains "$ERR" "git-mode-check"
check "CRLF still fixed" has_cr "$R2/c.sh"
check "stdout additionalContext equals stderr" ctx_is PostToolUse "$ERR"
check "git-mode-check remedy is a status check, not update-index" contains "$ERR" "check the repo with: git -C"
check "git-mode-check report carries no update-index command" eval '! contains "$ERR" "update-index"'

echo "== relative file_path resolves against the payload cwd =="
mkdir -p "$REPOD/sub"
printf 'echo r\r\n' > "$REPOD/sub/rel.sh"
chmod 644 "$REPOD/sub/rel.sh"
git -C "$REPOD" add sub/rel.sh
git -C "$REPOD" update-index --chmod=-x sub/rel.sh
printf '{"session_id":"s1","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"sub/rel.sh"}}' "$(native_path "$REPOD")" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "exit 0" [ "$RC" -eq 0 ]
check "CRLF fixed in <cwd>/sub/rel.sh" has_cr "$REPOD/sub/rel.sh"
check "index of sub/rel.sh is 100755" [ "$(git -C "$REPOD" ls-files -s sub/rel.sh | cut -c1-6)" = "100755" ]

echo "== JSON-escaped path: \\/ separators =="
printf 'echo s\r\n' > "$REPOD/slash.sh"
esc_path="$("$PYBIN" -c 'import sys; print(sys.argv[1].replace("/", "\\/"), end="")' "$(native_path "$REPOD/slash.sh")")"
printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$NOGIT_NATIVE" "$esc_path" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "exit 0" [ "$RC" -eq 0 ]
check "file found and CRLF fixed" has_cr "$REPOD/slash.sh"

if command -v cygpath >/dev/null 2>&1; then
    echo "== Windows backslash path (cygpath -w), as Claude Code on Windows sends it =="
    printf 'echo w\r\n' > "$REPOD/win.sh"
    git -C "$REPOD" add win.sh
    git -C "$REPOD" update-index --chmod=-x win.sh
    win_json="$("$PYBIN" -c 'import sys; print(sys.argv[1].replace("\\", "\\\\"), end="")' "$(cygpath -w "$REPOD/win.sh")")"
    printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$NOGIT_NATIVE" "$win_json" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "exit 0" [ "$RC" -eq 0 ]
    check "CRLF fixed" has_cr "$REPOD/win.sh"
    check "index of win.sh is 100755 (dirname of C:\\... is the file's dir)" [ "$(git -C "$REPOD" ls-files -s win.sh | cut -c1-6)" = "100755" ]
    check "stdout additionalContext equals stderr" ctx_is PostToolUse "$ERR"
else
    echo "== Windows backslash path without the file: silent, no crash =="
    printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"C:\\\\x\\\\y.sh"}}' "$NOGIT_NATIVE" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "exit 0, no output" quiet0
fi

if $POSIX_MODES; then
    echo "== names with a quote, a backslash and ESC: valid JSON =="
    QB="$REPOD/q\"uo\\te.sh"
    printf 'echo qb\r\n' > "$QB"
    printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$NOGIT_NATIVE" "$REPOD/q\\\"uo\\\\te.sh" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "quote+backslash: exit 0" [ "$RC" -eq 0 ]
    check "quote+backslash: file found (JSON-unescaped) and fixed" has_cr "$QB"
    check "quote+backslash: additionalContext equals stderr" ctx_is PostToolUse "$ERR"

    E="$REPOD/e"$'\033'"x.sh"
    printf 'echo e\r\n' > "$E"
    # RFC 8259 JSON-escaped ESC (\u001b), as real JSON serializers send control characters;
    # dispatch.py pre-emission Step 2 strips C0 ESC (U+001B) from emitted stdout/stderr (RFC-0017).
    printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s/e\\u001bx.sh"}}' "$NOGIT_NATIVE" "$REPOD" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "ESC: exit 0" [ "$RC" -eq 0 ]
    check "ESC: file found and CRLF fixed" has_cr "$E"
    check "ESC: stdout strips C0 ESC (no \\u001b)" eval '! contains "$OUT" '\''\u001b'\'''
    check "ESC: stdout has no raw ESC" eval '! contains "$OUT" "$(printf "\033")"'
    check "ESC: additionalContext (decoded) equals stderr" ctx_is PostToolUse "$ERR"

    # Unescaped raw ESC inside a JSON string is invalid RFC 8259 JSON: dispatch.py fails open
    printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$NOGIT_NATIVE" "$E" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "raw unescaped ESC in JSON: fail-open silent, exit 0" quiet0

    echo "== symlink parent before .. resolves component-wise against payload cwd =="
    mkdir -p "$REPOD/sym_sub/deep"
    printf '#!/usr/bin/env bash\r\necho real\r\n' > "$REPOD/sym_sub/sym_target.sh"
    printf '#!/usr/bin/env bash\r\necho decoy\r\n' > "$REPOD/sym_target.sh"
    chmod 644 "$REPOD/sym_sub/sym_target.sh" "$REPOD/sym_target.sh"
    git -C "$REPOD" add sym_sub/sym_target.sh sym_target.sh
    git -C "$REPOD" update-index --chmod=-x sym_sub/sym_target.sh sym_target.sh
    ln -s sym_sub/deep "$REPOD/linkSrc"
    printf '{"session_id":"s1","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"linkSrc/../sym_target.sh"}}' "$(native_path "$REPOD")" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "symlink traversal: exit 0" [ "$RC" -eq 0 ]
    check "symlink traversal: real sym_sub/sym_target.sh CRLF fixed" has_cr "$REPOD/sym_sub/sym_target.sh"
    check "symlink traversal: real sym_sub/sym_target.sh index 100755" [ "$(git -C "$REPOD" ls-files -s sym_sub/sym_target.sh | cut -c1-6)" = "100755" ]
    check "symlink traversal: decoy root sym_target.sh untouched" eval '! has_cr "$REPOD/sym_target.sh"'
    check "symlink traversal: decoy root sym_target.sh index still 100644" [ "$(git -C "$REPOD" ls-files -s sym_target.sh | cut -c1-6)" = "100644" ]

    printf '#!/usr/bin/env bash\r\necho alias\r\n' > "$REPOD/sym_sub/aliased.sh"
    chmod 644 "$REPOD/sym_sub/aliased.sh"
    ln -s sym_sub/aliased.sh "$REPOD/run_alias"
    printf '{"session_id":"s1","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"run_alias"}}' "$(native_path "$REPOD")" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check "non-.sh symlink to .sh: exit 0" [ "$RC" -eq 0 ]
    check "non-.sh symlink to .sh: target CRLF fixed" has_cr "$REPOD/sym_sub/aliased.sh"

    printf 'keep me\r\n' > "$REPOD/notes.txt"
    ln -s notes.txt "$REPOD/fake.sh"
    payload "$REPOD/fake.sh" > "$WORK/p.json"
    run_fixup "$WORK/p.json"
    check ".sh symlink to .txt: silent, exit 0" quiet0
    check ".sh symlink to .txt: notes.txt untouched" eval '! has_cr "$REPOD/notes.txt"'
else
    skip "names with a quote, a backslash or ESC (not valid on NTFS)"
fi

echo "== file name with spaces and a quote-like character =="
H="$REPOD/my file's.sh"
printf 'echo x\r\n' > "$H"
payload "$H" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "exit 0" [ "$RC" -eq 0 ]
check "stdout is valid JSON with the name" ctx_has PostToolUse "my file's.sh"

echo "== Grok Build: write (file_path) and search_replace (path) =="
# Grok-shaped PostToolUse payloads (b2eb-1-gbprobe, 2026-12-10, grok 2.0.15):
# camelCase keys plus the Claude Code snake_case aliases. The daemon route
# sends file_path; the docs name the file in path on other routes.
GROK_COMMON="\"sessionId\":\"g1\",\"session_id\":\"g1\",\"cwd\":\"$NOGIT_NATIVE\",\"workspaceRoot\":\"$NOGIT_NATIVE\",\"hookEventName\":\"post_tool_use\",\"hook_event_name\":\"PostToolUse\",\"toolUseId\":\"toolu_01G\",\"tool_use_id\":\"toolu_01G\",\"toolInputTruncated\":false,\"durationMs\":3,\"duration_ms\":3,\"isBackgrounded\":false"
grok_payload() {  # grok_payload <tool> <tool_input JSON object> [transcript path] > file
    printf '{%s,"transcriptPath":"%s","transcript_path":"%s","toolName":"%s","tool_name":"%s","toolInput":%s,"tool_input":%s,"toolResult":{"success":true},"tool_response":{"success":true}}' \
        "$GROK_COMMON" "${3:-/x/g1.jsonl}" "${3:-/x/g1.jsonl}" "$1" "$1" "$2" "$2"
}
GW="$REPOD/grok-w.sh"
printf '#!/usr/bin/env bash\r\necho gw\r\n' > "$GW"
chmod 644 "$GW"
git -C "$REPOD" add grok-w.sh
git -C "$REPOD" update-index --chmod=-x grok-w.sh
grok_payload write "{\"file_path\":\"$(native_path "$GW")\",\"content\":\"x\"}" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "Grok write (claude-code compat): exit 0" [ "$RC" -eq 0 ]
check "Grok write (claude-code compat): CRLF removed" has_cr "$GW"
if $POSIX_MODES; then
    check "Grok write (claude-code compat): executable on disk" [ -x "$GW" ]
fi
check "Grok write (claude-code compat): index is 100755" [ "$(git -C "$REPOD" ls-files -s grok-w.sh | cut -c1-6)" = "100755" ]
check "Grok write (claude-code compat): stderr reports the fix" contains "$ERR" "sh-file-fixup: grok-w.sh — fixed:"
check "Grok write (claude-code compat): stdout additionalContext equals stderr" ctx_is PostToolUse "$ERR"

GW2="$REPOD/grok-w2.sh"
printf '#!/usr/bin/env bash\r\necho gw2\r\n' > "$GW2"
chmod 644 "$GW2"
git -C "$REPOD" add grok-w2.sh
git -C "$REPOD" update-index --chmod=-x grok-w2.sh
grok_payload write "{\"file_path\":\"$(native_path "$GW2")\",\"content\":\"x\"}" > "$WORK/p.json"
run_fixup_grok "$WORK/p.json"
check "Grok write (grok-tui): exit 0" [ "$RC" -eq 0 ]
check "Grok write (grok-tui): CRLF removed" has_cr "$GW2"
if $POSIX_MODES; then
    check "Grok write (grok-tui): executable on disk" [ -x "$GW2" ]
fi
check "Grok write (grok-tui): index is 100755" [ "$(git -C "$REPOD" ls-files -s grok-w2.sh | cut -c1-6)" = "100755" ]
check "Grok write (grok-tui): stdout additionalContext reports the fix" ctx_has PostToolUse "sh-file-fixup: grok-w2.sh — fixed:"
check "Grok write (grok-tui): no stderr" [ -z "$ERR" ]

GS="$REPOD/grok-s.sh"
printf '#!/usr/bin/env bash\r\necho gs\r\n' > "$GS"
chmod 644 "$GS"
grok_payload search_replace "{\"path\":\"$(native_path "$GS")\",\"old_string\":\"a\",\"new_string\":\"b\"}" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "Grok search_replace path: exit 0" [ "$RC" -eq 0 ]
check "Grok search_replace path: CRLF removed" has_cr "$GS"
check "Grok search_replace path: stdout additionalContext equals stderr" ctx_is PostToolUse "$ERR"

GT="$REPOD/grok-t.sh"
printf '#!/usr/bin/env bash\r\necho gt\r\n' > "$GT"
grok_payload search_replace '{"old_string":"a","new_string":"b"}' "$(native_path "$GT")" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "only transcript_path names a .sh: exit 0, no output" quiet0
check "only transcript_path names a .sh: file left alone" eval '! has_cr "$GT"'

printf 'x\r\n' > "$REPOD/grok-f.txt"
grok_payload search_replace "{\"file_path\":\"$(native_path "$REPOD/grok-f.txt")\",\"path\":\"$(native_path "$GT")\"}" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "file_path wins over path: exit 0, no output" quiet0
check "file_path wins over path: the path file left alone" eval '! has_cr "$GT"'

echo "== Telemetry (hook_fire event) =="
TF="$REPOD/tel.sh"
printf '#!/usr/bin/env bash\r\necho tel\r\n' > "$TF"
printf '{"session_id":"fixup-sid","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"%s"}}' \
    "$(native_path "$REPOD")" "$(native_path "$TF")" > "$WORK/p.json"
run_fixup "$WORK/p.json" "$REPOD"
EV="$REPOD/.scratch/session-fixup-sid/events.jsonl"
check "hook_fire telemetry emitted" contains "$(cat "$EV" 2>/dev/null || echo none)" '"type":"hook_fire","src":"fixup"'
check "hook_fire telemetry names file tel.sh" contains "$(cat "$EV" 2>/dev/null || echo none)" '"file":"tel.sh"'

echo "== exemptions: silent, exit 0 =="
printf 'x\r\n' > "$REPOD/c.txt"
payload "$REPOD/c.txt" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "non-.sh: exit 0, no output" quiet0
check "non-.sh: CR left alone" eval '! has_cr "$REPOD/c.txt"'
payload "$REPOD/missing.sh" > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "missing file: exit 0, no output" quiet0
: > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "empty input: exit 0, no output" quiet0
printf '{"tool_input":{"file_path":' > "$WORK/p.json"
run_fixup "$WORK/p.json"
check "malformed input: exit 0, no output" quiet0

finish_tests "test-sh-file-fixup"
