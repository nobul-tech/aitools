#!/usr/bin/env bash
# test-config.sh -- tests for scripts/setup-user-config.sh (the config.json writer;
# the .ps1 writer: tests/profile/test-config.ps1)
#
# Each case builds an isolated HOME (fake dotprofile + config.json) and runs the
# writer with an injected machine id and hostname (AITOOLS_PROFILE_TEST_MACHINE_ID /
# _HOSTNAME). Asserts exit codes, the written config.json and the summary rows.
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness runs setup-user-config.sh on macOS/Linux and refuses Windows;
# setup-user-config.ps1 is tested on Windows by tests/profile/test-config.ps1.
# No NAME.windows golden is needed: both writers give the same results once paths
# are normalized. Parity between the two writers is checked against committed
# golden results, one per case: exit code, summary rows and config.json (temp root
# as <TMP>, path separators as /), tests/profile/golden/config-*.txt
# (tests/lib/platform-lib.sh golden_match). AITOOLS_TEST_UPDATE_GOLDEN=1 on
# macOS/Linux rewrites them from the .sh run. In the golden rows a JSON parser's
# message is <PARSE-ERROR> and the .ps1 writer's option names take the .sh
# spelling (norm_rows in both harnesses); each harness asserts its writer's exact
# text with has_row / has_row_like. The installer Step 11/12 helpers (the
# "install log helpers" block of aitools-install.sh/.ps1) run the same way: the .sh
# block here, the .ps1 block in tests/profile/test-config.ps1.
#
# Safe to re-run: every case runs under a temp HOME (removed on exit); the real
# HOME is never read or written. Exit 1 on failure.
# Usage: bash tests/profile/test-config.sh [--bash-only] [--help]
#   --bash-only  accepted for compatibility: the harness always runs only the .sh writer
#   AITOOLS_TEST_BASH=/bin/bash runs the .sh writer under another bash (e.g. macOS 3.2)

set -euo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment), so neither a uname shim
# on PATH nor an exported OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/profile/test-config.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/profile/test-config.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'last unless /^#/; print if $. > 1' "$0"
    exit 0
fi

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/platform-lib.sh
. "$REPO/tests/lib/platform-lib.sh"
SH="$REPO/scripts/setup-user-config.sh"
WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
BASH_BIN="${AITOOLS_TEST_BASH:-bash}"
GOLDEN_DIR="$REPO/tests/profile/golden"
GOLDEN_TMP="$WORK"
LANG_RUN=sh   # the writer under test (the .ps1 writer: tests/profile/test-config.ps1)

PASS=0
FAIL=0
SKIP=0
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }

ID_MAC="3D4DF2A5-7D91-5AF9-9944-4FEEBAAE3CF5"        # as macOS reports it (upper case)
KEY_MAC="3d4df2a5-7d91-5af9-9944-4feebaae3cf5"       # the profiles key (lower-cased id)
# H / DP: the case HOME and the dotprofile in it. Every path written into a fixture
# or passed as an argument uses them.
H="$WORK/home"
DP="$H/repos/aitools-nobul-jose"
CFG="$H/.aitools/config.json"
CASE_ENV=""

# write_profile MAC_KEY MAC_ALIAS_LINE MAC_ID MAC_HOST -- profile.json, revision 2.2
# shape: this machine's profile under MAC_KEY, plus "laptop", an unclaimed 2.1 entry
# (alias-keyed, no machine.id). MAC_ALIAS_LINE is the entry's "alias" line ("" = none);
# MAC_ID "" = no machine.id.
write_profile() {
    local key="$1" alias_line="$2" id="$3" host="$4" id_line=""
    if [ -n "$id" ]; then id_line="\"id\": \"$id\","; fi
    mkdir -p "$DP"
    cat > "$DP/profile.json" <<JSON
{
  "version": 2,
  "meta": { "schemaRevision": "2.2" },
  "identity": {
    "github": "nobul-jose",
    "name": "Jose",
    "company": "nobul-tech",
    "git": {
      "name": "Jose",
      "email": "jose@nobul.tech"
    }
  },
  "profiles": {
    "$key": {
      $alias_line
      "machine": {
        $id_line
        "hostname": "$host"
      }
    },
    "laptop": {
      "company": "Nobul",
      "machine": {
        "hostname": "Joses-MBP"
      }
    }
  }
}
JSON
}
# profile_with_id -- this machine registered under its id (revision 2.2)
profile_with_id() { write_profile "$KEY_MAC" '"alias": "nobul-mac",' "$KEY_MAC" nobul-mac; }
# profile_legacy -- the same machine, still keyed by alias (revision 2.1): the
# resolver matches it by machine.id and advises migrate
profile_legacy() { write_profile nobul-mac "" "$ID_MAC" nobul-mac; }

reset_home() { rm -rf "$H"; mkdir -p "$H/repos" "$H/.aitools"; }

# run_writer ARGS... -- run the .sh writer; sets RC; summary rows in $H/summary.txt.
run_writer() {
    : > "$H/summary.txt"
    RC=0
    # shellcheck disable=SC2086  # CASE_ENV is a list of VAR=value words
    env HOME="$H" AITOOLS_LOG_DIR="$H/.aitools/logs" AITOOLS_SUMMARY_FILE="$H/summary.txt" \
        AITOOLS_PROFILE_TEST_MACHINE_ID="$ID_MAC" AITOOLS_PROFILE_TEST_HOSTNAME=nobul-mac $CASE_ENV \
        "$BASH_BIN" "$SH" "$@" < /dev/null > "$WORK/out.txt" 2>&1 || RC=$?
}

# norm_json FILE -- config.json as compared: CR removed, JSON-escaped backslashes
# turned into slashes, and WORK (letter case ignored) replaced by <TMP>. The same
# rule as norm_json in tests/profile/test-config.ps1, the Windows harness.
norm_json() {
    NW="$WORK" perl -pe 's/\r//g; s{\\\\}{/}g; s/\Q$ENV{NW}\E/<TMP>/gi' "$1"
}

# norm_rows FILE -- the summary rows as compared with the golden file: a JSON
# parser's message after "is invalid JSON: " (up to ") -- rebuilt" or the end of
# the record) is <PARSE-ERROR>. The parsers differ by writer (aitools-json.pl:
# "invalid JSON at byte N: ..."; .NET in the .ps1 writer) and N depends on the
# fixture's temp path; each harness asserts its own text (has_row / has_row_like).
# The same rule as norm_rows in tests/profile/test-config.ps1, which also writes
# the .ps1 writer's option names in the .sh spelling (-MachineId -> --machine-id).
norm_rows() {
    perl -pe 's/\r//g; s/ is invalid JSON: .*?(?=\) -- rebuilt|$)/ is invalid JSON: <PARSE-ERROR>/' "$1"
}

# case_run NAME RC SETUP ARGS... -- SETUP builds the fixture; one writer run.
# RAWJ: config.json as written ("" file = none); OUTJ: normalized (norm_json);
# SUMM: summary rows; OUT: console output (CR and colours removed). The result
# (exit code, rows, config.json) must equal the golden file config-NAME.txt.
case_run() {
    local name="$1" want="$2" setup="$3"; shift 3
    CASE="$name"
    "$setup"
    run_writer "$@"
    RAWJ="$WORK/$name.json"; OUTJ="$WORK/$name.njson"; SUMM="$WORK/$name.summary"; OUT="$WORK/$name.out"
    cp "$CFG" "$RAWJ" 2>/dev/null || : > "$RAWJ"  # no config = empty copy (asserted by the cases)
    norm_json "$RAWJ" > "$OUTJ"
    perl -pe 's/\r//g' "$H/summary.txt" > "$SUMM"
    perl -pe 's/\e\[[0-9;]*m//g; s/\r//g' "$WORK/out.txt" > "$OUT"
    if [ "$RC" -eq "$want" ]; then ok "$name: $LANG_RUN exit $RC"
    else bad "$name: $LANG_RUN exit $RC, want $want"; perl -pe 's/^/       /' "$OUT"; fi
    { printf 'exit %s\n-- summary rows\n' "$RC"; norm_rows "$SUMM"; printf -- '-- config.json\n'; cat "$OUTJ"; } > "$WORK/$name.result"
    if golden_match "config-$name.txt" "$WORK/$name.result"; then ok "$name: exit, rows and config.json match golden (sh and ps1 share it)"
    else bad "$name: result differs from golden config-$name.txt"; fi
}
has_json() {  # has_json PERL-REGEX -- the written config (normalized) matches (whole file, /s)
    if perl -0777 -ne 'BEGIN { $r = shift @ARGV } exit(/$r/s ? 0 : 1)' "$1" "$OUTJ"; then ok "$CASE: config /$1/"
    else bad "$CASE: config lacks /$1/"; perl -pe 's/^/       /' "$OUTJ"; fi
}
has_row() {  # has_row LINE -- the summary has this exact row
    if grep -qxF "$1" "$SUMM"; then ok "$CASE: row $1"
    else bad "$CASE: no row '$1'"; perl -pe 's/^/       /' "$SUMM"; fi
}
no_row_like() {
    if grep -q "$1" "$SUMM"; then bad "$CASE: unexpected row /$1/"; perl -pe 's/^/       /' "$SUMM"; else ok "$CASE: no row /$1/"; fi
}
has_row_like() {  # has_row_like PERL-REGEX -- a summary row matches (for a text with a path or a parser message)
    if perl -ne 'BEGIN { $r = shift @ARGV; $f = 0 } chomp; $f = 1 if /$r/; END { exit($f ? 0 : 1) }' "$1" "$SUMM"; then ok "$CASE: row /$1/"
    else bad "$CASE: no row /$1/"; perl -pe 's/^/       /' "$SUMM"; fi
}
no_json() {  # no_json PERL-REGEX -- the written config (normalized) does not match
    if perl -0777 -ne 'BEGIN { $r = shift @ARGV } exit(/$r/s ? 1 : 0)' "$1" "$OUTJ"; then ok "$CASE: config has no /$1/"
    else bad "$CASE: config has /$1/"; perl -pe 's/^/       /' "$OUTJ"; fi
}
rows_n() {  # rows_n N PREFIX -- the summary has exactly N rows starting with PREFIX
    local n
    n=$(grep -c "^$2" "$SUMM") || n=0  # grep -c exits 1 on zero matches; the count is still printed
    if [ "$n" -eq "$1" ]; then ok "$CASE: $1 row(s) $2"; else bad "$CASE: $n row(s) $2, want $1"; perl -pe 's/^/       /' "$SUMM"; fi
}
out_has() {  # out_has TEXT -- the writer's console output contains TEXT
    if grep -qF -- "$1" "$OUT"; then ok "$CASE: $LANG_RUN output has '$1'"
    else bad "$CASE: $LANG_RUN output lacks '$1'"; perl -pe 's/^/       /' "$OUT"; fi
}
log_has() {  # log_has TEXT -- deploy.log (of the last writer run) contains TEXT
    if grep -qF -- "$1" "$H/.aitools/logs/deploy.log"; then ok "$CASE: deploy.log has '$1'"
    else bad "$CASE: deploy.log lacks '$1'"; fi
}

printf 'setup-user-config tests (%s: %s writer)\n' "$TEST_PLATFORM" "$LANG_RUN"
BOOT=(--repos-path "$H/repos" --repo-path "$H/repos/aitools")

# C1 fresh machine with a dotprofile: created, derived values, meta
fix_fresh() { reset_home; profile_with_id; }
case_run c1-fresh 0 fix_fresh "${BOOT[@]}" --github-user nobul-jose
has_row "OK|aitools config|created"
has_json '\A\{\n  "version": 3,\n  "reposPath": "[^"]+\/repos",\n  "repoPath": "[^"]+\/repos\/aitools",\n  "googleDrives": \[\],\n  "githubUser": "nobul-jose",\n  "userRepoPath": "[^"]+\/aitools-nobul-jose",\n  "machineId": "'"$KEY_MAC"'",\n  "machineAlias": "nobul-mac",\n  "meta": \{\n    "intent": \{\n      "purpose": "Per-machine pointers'
has_json '"writer": "setup-user-config",\n    "derivedFrom": "profile.json"\n  \}\n\}\n\z'
rows_n 0 "ACTION"

# C2 re-run on the result: verified, no write
fix_rerun() { fix_fresh; cp "$WORK/c1-fresh.json" "$CFG"; }
case_run c2-verified 0 fix_rerun
has_row "OK|aitools config|verified"
if cmp -s "$RAWJ" "$WORK/c1-fresh.json"; then ok "c2-verified: file unchanged"; else bad "c2-verified: file changed"; fi
if ls "$H/.aitools/" | grep 'config.json.bak' >/dev/null; then bad "c2-verified: a backup was written"; else ok "c2-verified: no backup (no write)"; fi

# C3 existing v2 config: extra keys kept in place, stale alias re-derived, version 3
fix_v2() {
    reset_home; profile_with_id
    cat > "$CFG" <<JSON
{
  "version": 2,
  "reposPath": "$H/repos",
  "repoPath": "$H/repos/aitools",
  "custom": { "keep": true },
  "googleDrives": [ { "path": "/gd", "account": "a@b.c", "label": "" } ],
  "userRepoPath": "$DP",
  "machineAlias": "new-mac"
}
JSON
}
case_run c3-upgrade 0 fix_v2
has_row "OK|aitools config|updated"
has_row "DETAIL|aitools config|version updated"
has_row "DETAIL|aitools config|machineAlias updated"
has_row "DETAIL|aitools config|machineId updated"
has_json '"custom": \{\n    "keep": true\n  \},\n  "googleDrives": \[\n    \{\n      "path": "\/gd"'
has_json '"machineAlias": "nobul-mac",\n  "githubUser": "nobul-jose",\n  "machineId": "'"$KEY_MAC"'",\n  "meta"'
if ls "$H/.aitools/" | grep 'config.json.bak' >/dev/null; then ok "c3-upgrade: backup written"; else bad "c3-upgrade: no backup"; fi

# C4 corrupt config: rebuilt with salvaged keys, one WARN that names the file and
# the parser's reason (logging.md 8.3: the rebuild is the event's one warning)
fix_corrupt() {
    reset_home; profile_with_id
    printf '{ "reposPath": "%s", "repoPath": "%s", "machineAlias": "laptop", oops\n' "$H/repos" "$H/repos/aitools" > "$CFG"
}
RE_REBUILT='^WARN\|aitools config\|.*[/\\]\.aitools[/\\]config\.json was not valid JSON \(.*[/\\]\.aitools[/\\]config\.json is invalid JSON: .+\) -- rebuilt; the invalid copy was backed up$'
case_run c4-corrupt 0 fix_corrupt
has_row_like "$RE_REBUILT"
rows_n 1 "WARN"
has_json '\A\{\n  "reposPath": "[^"]+",\n  "repoPath": "[^"]+",\n  "machineAlias": "nobul-mac",\n  "version": 3'
has_json '"machineId": "'"$KEY_MAC"'"'

# C5 no dotprofile: bootstrap keys only, githubUser from the argument
fix_nodp() { reset_home; }
case_run c5-no-dotprofile 0 fix_nodp "${BOOT[@]}" --github-user someone
has_row "OK|aitools config|created"
has_json '"githubUser": "someone",\n  "meta"'
has_json '"derivedFrom": "bootstrap only"'

# C6 missing bootstrap values: error, nothing written
case_run c6-no-bootstrap 1 fix_nodp
has_row "ERROR|aitools config|merged config rejected -- existing file left untouched|missing bootstrap reposPath, repoPath (run aitools install)"
if [ ! -s "$RAWJ" ]; then ok "c6-no-bootstrap: no config written"; else bad "c6-no-bootstrap: config written"; fi

# C7 no machine match: ERROR + ACTION, existing alias kept
KEY_OTHER="aaaaaaaa-1111-2222-3333-444444444444"
fix_nomatch() {
    fix_v2
    write_profile "$KEY_OTHER" '"alias": "nobul-mac",' "$KEY_OTHER" elsewhere
}
# The reason is the resolver's error line (logging.md 8.3: every error has a reason)
R_NOMATCH="no profile matches this machine (machine.id $ID_MAC, hostname nobul-mac) -- run: aitools user init"
case_run c7-no-match 1 fix_nomatch
has_row "ERROR|machine profile|no machine match|$R_NOMATCH"
has_row "ACTION||Run: aitools user init (profiles: nobul-mac, laptop)"
rows_n 1 "ACTION"
has_json '"machineAlias": "new-mac"'
no_json '"machineId"'

# C8 dry run: nothing written
case_run c8-dry-run 0 fix_v2 --dry-run
has_row "OK|aitools config|dry-run: would update"
if grep -q '"version": 2' "$RAWJ"; then ok "c8-dry-run: config untouched"; else bad "c8-dry-run: config changed"; fi

# C8b dry run writes nothing under ~/.aitools, not even a temp file: it succeeds
# with ~/.aitools read-only (logs go to the writable logs/ below it). The Windows
# harness has no chmod: it checks the dry run with a writable directory.
fix_dry_ro() {
    if [ -d "$H/.aitools" ]; then chmod 755 "$H/.aitools"; fi
    fix_v2
    mkdir -p "$H/.aitools/logs"
    chmod 555 "$H/.aitools"
}
case_run c8b-dry-run-readonly 0 fix_dry_ro --dry-run
chmod 755 "$H/.aitools"
has_row "OK|aitools config|dry-run: would update"
no_row_like "merge failed"

# C9 drives: a non-empty array replaces, an empty one keeps
case_run c9-drives 0 fix_v2 --drives-json '[{"path":"/Volumes/GD/My Drive","account":"x@y.z","label":""}]'
has_json '"googleDrives": \[\n    \{\n      "path": "\/Volumes\/GD\/My Drive",\n      "account": "x\@y.z",\n      "label": ""\n    \}\n  \]'
case_run c9-drives-empty 0 fix_v2 --drives-json '[]'
has_json '"path": "\/gd"'

# C10 explicit choice (user init's): --machine-id selects this machine's profile by
# its key (any case); machineId + display machineAlias are saved
case_run c10-machine-id 0 fix_v2 --machine-id "$ID_MAC"
has_row "OK|aitools config|updated"
out_has "machineAlias=nobul-mac via=override"
has_json '"machineAlias": "nobul-mac"'
has_json '"machineId": "'"$KEY_MAC"'"'
# C10b the deprecated --machine-alias is still accepted for one release (detail line);
# the chosen 2.1 profile has no machine.id: one warning with its ACTION (write_action:
# a WARN record and an ACTION record), the status row stays OK
case_run c10b-deprecated-alias 0 fix_v2 --machine-alias laptop
has_json '"machineAlias": "laptop"'
no_json '"machineId"'
has_row "OK|aitools config|updated"
has_row "WARN|aitools config|profile \"laptop\" has no machine.id (matched by override) -- run: aitools user init"
has_row "ACTION||Run: aitools user init (registers this machine)"
rows_n 1 "ACTION"
log_has "[detail] deprecated flag:"
# C10c both flags: bad arguments, the reason says which
case_run c10c-both-flags 1 fix_v2 --machine-id "$ID_MAC" --machine-alias nobul-mac
has_row "ERROR|aitools config|bad arguments|pass --machine-id or --machine-alias, not both (see --help)"
# C10d an unknown --machine-id: no machine match, nothing derived is saved
case_run c10d-unknown-id 1 fix_v2 --machine-id "$KEY_OTHER"
has_row "ERROR|machine profile|no machine match|override alias \"$KEY_OTHER\" not in profiles (nobul-mac, laptop)"
has_json '"machineAlias": "new-mac"'

# C11 AITOOLS_USER_REPO_PATH: used for the run, not saved
fix_env() { reset_home; profile_with_id; cp -R "$DP" "$H/envdp"; fix_v2_cfg_only; }
fix_v2_cfg_only() { printf '{ "version": 3, "reposPath": "%s", "repoPath": "%s" }\n' "$H/repos" "$H/repos/aitools" > "$CFG"; }
CASE_ENV="AITOOLS_USER_REPO_PATH=$H/envdp"
case_run c11-env 0 fix_env
CASE_ENV=""
if grep -q '"userRepoPath"' "$RAWJ"; then bad "c11-env: userRepoPath saved from the env override"; else ok "c11-env: userRepoPath not saved"; fi
has_json '"machineAlias": "nobul-mac"'

# C13 cached alias names a 2.1 profile without machine.id (not registered): written;
# the advice is one ACTION with its warning (a WARN record), the config row stays OK
fix_unreg() {
    fix_v2
    write_profile nobul-mac "" "" nobul-mac
    perl -pi -e 's/"new-mac"/"nobul-mac"/' "$CFG"
}
case_run c13-unregistered 0 fix_unreg
has_row "OK|aitools config|updated"
has_row "WARN|aitools config|profile \"nobul-mac\" has no machine.id (matched by alias) -- run: aitools user init"
rows_n 1 "WARN"
has_row "ACTION||Run: aitools user init (registers this machine)"
rows_n 1 "ACTION"
no_json '"machineId"'
out_has "COMPLETED with 1 warning(s)"

# C17 legacy 2.1 profile (alias-keyed, matched by machine.id): the resolver's
# "run: aitools-profile migrate" advice is ONE ACTION naming the user-facing command
# (aitools user init re-keys), with its one warning (write_action: one WARN record
# that names the same command); no machineId (not an id-keyed profile)
fix_legacy() { reset_home; profile_legacy; }
case_run c17-legacy-migrate 0 fix_legacy "${BOOT[@]}"
has_row "OK|aitools config|created"
has_row "ACTION||Run: aitools user init (re-keys machine profiles by machine id)"
rows_n 1 "ACTION"
has_row "WARN|aitools config|profile \"nobul-mac\" is keyed by alias -- run: aitools user init"
rows_n 1 "WARN"
has_json '"machineAlias": "nobul-mac"'
no_json '"machineId"'
log_has "run: aitools-profile migrate"

# C18 a real problem (stored hostname differs: renamed, or a clone sharing the id):
# one warning (its WARN record) with the one ACTION. The status row stays OK:
# write_summary never recolours a status (reference/logging.md 8.3; the OK -> WARN
# promotion is gone). The event counts once (it counted twice before I3 G3b)
fix_clone() { reset_home; write_profile "$KEY_MAC" '"alias": "nobul-mac",' "$KEY_MAC" other-host; }
case_run c18-real-warning 0 fix_clone "${BOOT[@]}"
has_row "OK|aitools config|created"
has_row "WARN|aitools config|profile \"nobul-mac\" was registered with hostname \"other-host\", this machine is \"nobul-mac\" -- renamed or cloned -- run: aitools user init"
rows_n 1 "WARN"
has_row "ACTION||Run: aitools user init (updates this machine's profile)"
rows_n 1 "ACTION"
out_has "COMPLETED with 1 warning(s)"
has_json '"machineId": "'"$KEY_MAC"'"'

# C19 this machine's id cannot be detected: the cached machineId selects the profile
# (via=config) and is kept; the undetectable id is a real warning, and the status
# row stays OK (no promotion: reference/logging.md 8.3)
fix_noid() { fix_fresh; cp "$WORK/c1-fresh.json" "$CFG"; }
CASE_ENV="AITOOLS_PROFILE_TEST_MACHINE_ID=none"
case_run c19-id-unavailable 0 fix_noid
CASE_ENV=""
has_row "OK|aitools config|verified"
has_row "WARN|aitools config|machine id unavailable: no machine id (test value)"
if cmp -s "$RAWJ" "$WORK/c1-fresh.json"; then ok "c19-id-unavailable: machineId kept, file unchanged"; else bad "c19-id-unavailable: file changed"; fi
log_has "machineAlias=nobul-mac via=config"

# C20 a cached machineId that the match does not confirm (2.1 profile matched by
# machine.id) is removed, so the machineAlias cache (resolver step 4L) stays usable
fix_stale_mid() {
    reset_home; profile_legacy
    printf '{ "version": 3, "reposPath": "%s", "repoPath": "%s", "machineId": "%s", "machineAlias": "nobul-mac" }\n' \
        "$H/repos" "$H/repos/aitools" "$KEY_OTHER" > "$CFG"
}
case_run c20-stale-machine-id 0 fix_stale_mid
has_row "OK|aitools config|updated"
has_row "DETAIL|aitools config|machineId updated"
has_row "WARN|aitools config|profile \"nobul-mac\" is keyed by alias -- run: aitools user init"
no_json '"machineId"'
has_json '"machineAlias": "nobul-mac"'
out_has "cached machineId \"$KEY_OTHER\" removed"

# C21 machineId is salvaged from a corrupt config (the id is undetectable, so no
# machineId is derived: the salvaged value is the one written)
fix_corrupt_mid() {
    reset_home; profile_with_id
    printf '{ "reposPath": "%s", "repoPath": "%s", "machineId": "%s", oops\n' "$H/repos" "$H/repos/aitools" "$KEY_MAC" > "$CFG"
}
CASE_ENV="AITOOLS_PROFILE_TEST_MACHINE_ID=none"
case_run c21-salvage-machine-id 0 fix_corrupt_mid
CASE_ENV=""
has_row_like "$RE_REBUILT"
has_json '"machineId": "'"$KEY_MAC"'"'
out_has "Recovered machineId from the invalid config"

# C22 --no-machine (user init left this machine unregistered): the caller owns machine
# registration. No profile matches this machine: no ERROR, no ACTION, exit 0; every
# other field is written; machineId / machineAlias are kept exactly as they were
KEY_KEEP="bbbbbbbb-5555-6666-7777-888888888888"
fix_nm_nomatch() {
    fix_nomatch
    perl -pi -e 's/"machineAlias": "new-mac"/"machineAlias": "new-mac",\n  "machineId": "'"$KEY_KEEP"'"/' "$CFG"
}
case_run c22-no-machine-unmatched 0 fix_nm_nomatch --no-machine --github-user nobul-jose
has_row "OK|aitools config|updated"
rows_n 0 "ERROR"
rows_n 0 "ACTION"
has_json '"machineAlias": "new-mac"'
has_json '"machineId": "'"$KEY_KEEP"'"'
has_json '"githubUser": "nobul-jose"'
has_json '"version": 3'
has_json '"userRepoPath": "[^"]+\/aitools-nobul-jose"'
out_has "COMPLETED successfully"
out_has "machine registration is left to the caller"
log_has "no profile matches this machine"
log_has ": left to the caller)"  # "(--no-machine: ..." (bash) / "(-NoMachine: ..." (PowerShell)
# C22b the same fixture without the flag still reports it (C7 behaviour unchanged)
case_run c22b-unmatched-without-flag 1 fix_nm_nomatch --github-user nobul-jose
has_row "ERROR|machine profile|no machine match|$R_NOMATCH"
rows_n 1 "ACTION"
# C22c profile.json with no machine profiles: unregistered too, nothing reported
fix_nm_empty() {
    fix_v2
    printf '{ "version": 2, "meta": { "schemaRevision": "2.2" }, "identity": { "github": "nobul-jose" }, "profiles": {} }\n' > "$DP/profile.json"
}
case_run c22c-no-machine-no-profiles 0 fix_nm_empty --no-machine
rows_n 0 "ERROR"
rows_n 0 "ACTION"
has_json '"machineAlias": "new-mac"'
# C22d unregistered 2.1 profile (C13 fixture): the registration ACTION is the caller's
case_run c22d-no-machine-unregistered 0 fix_unreg --no-machine
has_row "OK|aitools config|updated"
rows_n 0 "ACTION"
rows_n 0 "WARN"
no_json '"machineId"'
has_json '"machineAlias": "nobul-mac"'
out_has "COMPLETED successfully"
# C22e a cached machineId the match would remove (C20) is kept with --no-machine
case_run c22e-no-machine-keeps-id 0 fix_stale_mid --no-machine
rows_n 0 "ACTION"
no_row_like "machineId updated"
has_json '"machineId": "'"$KEY_OTHER"'"'
has_json '"machineAlias": "nobul-mac"'
# C22f a legacy alias-keyed profile (C17): no migrate ACTION, machineAlias not written
case_run c22f-no-machine-legacy 0 fix_legacy "${BOOT[@]}" --no-machine
has_row "OK|aitools config|created"
rows_n 0 "ACTION"
no_json '"machineAlias"'
no_json '"machineId"'
# C22g other derivation errors are still reported: an invalid profile.json
fix_nm_badprofile() { fix_v2; printf '{ "version": 2, ' > "$DP/profile.json"; }
case_run c22g-no-machine-bad-profile 1 fix_nm_badprofile --no-machine
has_row "ERROR|profile.json|profile.json unusable|$DP/profile.json is invalid JSON: invalid JSON at byte 16: expected a string key"
# C22h --no-machine with a machine choice: bad arguments, nothing written
R_NM_ARGS="--no-machine leaves the machine to the caller: not with --machine-id or --machine-alias (see --help)"
case_run c22h-no-machine-and-id 1 fix_v2 --no-machine --machine-id "$ID_MAC"
has_row "ERROR|aitools config|bad arguments|$R_NM_ARGS"
rows_n 1 "ERROR"
if grep -q '"version": 2' "$RAWJ"; then ok "c22h-no-machine-and-id: config untouched"; else bad "c22h-no-machine-and-id: config changed"; fi
case_run c22i-no-machine-and-alias 1 fix_v2 --machine-alias laptop --no-machine
has_row "ERROR|aitools config|bad arguments|$R_NM_ARGS"
# C22k an ambiguous match (this machine.id on two profiles) is still an error
fix_nm_dupid() {
    fix_v2
    printf '{ "version": 2, "meta": { "schemaRevision": "2.2" }, "identity": { "github": "nobul-jose" }, "profiles": { "a": { "machine": { "id": "%s", "hostname": "nobul-mac" } }, "b": { "machine": { "id": "%s", "hostname": "nobul-mac" } } } }\n' "$ID_MAC" "$ID_MAC" > "$DP/profile.json"
}
case_run c22k-no-machine-ambiguous 1 fix_nm_dupid --no-machine
has_row "ERROR|machine profile|no machine match|machine.id $ID_MAC is registered on more than one profile: a, b"
# C22l --no-machine with --dry-run: nothing written, no machine rows
case_run c22l-no-machine-dry-run 0 fix_nm_nomatch --no-machine --dry-run
has_row "OK|aitools config|dry-run: would update"
rows_n 0 "ERROR"
rows_n 0 "ACTION"
if grep -q '"version": 2' "$RAWJ"; then ok "c22l-no-machine-dry-run: config untouched"; else bad "c22l-no-machine-dry-run: config changed"; fi

# C22j the help text names the flag (--no-machine)
CASE="c22j-help"
reset_home
RC=0
flag="--no-machine"
env HOME="$H" AITOOLS_LOG_DIR="$H/.aitools/logs" "$BASH_BIN" "$SH" --help < /dev/null > "$WORK/help.out" 2>&1 || RC=$?
if [ "$RC" -eq 0 ] && grep -qF -- "$flag" "$WORK/help.out"; then ok "c22j-help: $LANG_RUN help names $flag"
else bad "c22j-help: $LANG_RUN help (exit $RC) lacks $flag"; perl -pe 's/^/       /' "$WORK/help.out"; fi

# C14 relative bootstrap path: bad arguments, nothing written
case_run c14-relative 1 fix_nodp --repos-path repos --repo-path "$H/repos/aitools"
has_row "ERROR|aitools config|bad arguments|paths must be absolute: repos (see --help)"
if [ ! -s "$RAWJ" ]; then ok "c14-relative: no config written"; else bad "c14-relative: config written"; fi

# C15 double slash in a path value: validation failed, existing file untouched
case_run c15-double-slash 1 fix_v2 --repos-path "$H/repos//x"
has_row "ERROR|aitools config|merged config rejected -- existing file left untouched|double slash in a path value: \"$H/repos//x\""
if grep -q '"version": 2' "$RAWJ"; then ok "c15-double-slash: config untouched"; else bad "c15-double-slash: config changed"; fi

# C16 invalid profile.json: its own ERROR record (the resolver's line as the reason),
# not "no machine match"
fix_badprofile() { fix_v2; printf '{ "version": 2, ' > "$DP/profile.json"; }
case_run c16-bad-profile 1 fix_badprofile
has_row "ERROR|profile.json|profile.json unusable|$DP/profile.json is invalid JSON: invalid JSON at byte 16: expected a string key"
no_row_like "no machine match"
# Audit A-10: the error line names the record (WHAT: REASON), and the ACTION's
# instruction is logged right after it, at info (a consequence of the one error,
# not a second red line: I3 G3b, P1)
out_has "[error] profile.json unusable: $DP/profile.json is invalid JSON"
log_has "[info] config: Fix profile.json in the dotprofile (details in deploy.log)"

# C23 the resolver's two "unusable profile.json" states (PR #98 review m1): a v1 file
# ("is not v2") and a v2 file without a profiles object each have their own message,
# and both are an invalid profile.json, with or without --no-machine
fix_v1profile() { fix_v2; printf '{ "name": "Jose", "machines": [] }\n' > "$DP/profile.json"; }
case_run c23-v1-profile 1 fix_v1profile
has_row "ERROR|profile.json|profile.json unusable|profile.json is not v2"
has_row "ACTION||Fix profile.json in the dotprofile (details in deploy.log)"
rows_n 1 "ACTION"
no_row_like "no machine match"
log_has "[error] profile.json unusable: profile.json is not v2"
out_has "[info] config: Fix profile.json in the dotprofile (details in deploy.log)"
has_json '"machineAlias": "new-mac"'
fix_noprofiles() {
    fix_v2
    printf '{ "version": 2, "meta": { "schemaRevision": "2.2" }, "identity": { "github": "nobul-jose" } }\n' > "$DP/profile.json"
}
case_run c23b-no-profiles-object 1 fix_noprofiles
has_row "ERROR|profile.json|profile.json unusable|profile.json has no profiles object"
rows_n 1 "ACTION"
no_row_like "no machine match"
log_has "[error] profile.json unusable: profile.json has no profiles object"
case_run c23c-no-profiles-object-no-machine 1 fix_noprofiles --no-machine
has_row "ERROR|profile.json|profile.json unusable|profile.json has no profiles object"
rows_n 1 "ACTION"
case_run c23d-v1-profile-no-machine 1 fix_v1profile --no-machine
has_row "ERROR|profile.json|profile.json unusable|profile.json is not v2"
rows_n 1 "ACTION"
# C23e audit A-10 for the other ACTION: no machine match (C7 fixture): the error
# line, then the instruction at info
case_run c23e-no-match-log-line 1 fix_nomatch
has_row "ACTION||Run: aitools user init (profiles: nobul-mac, laptop)"
out_has "[error] no machine match: $R_NOMATCH"
out_has "[info] config: Run: aitools user init (profiles: nobul-mac, laptop)"

# C24 a config.json key that differs only in case from a managed key (PR #108 n-2):
# the merge fails, and the message names both keys; the file is untouched, no temp left
fix_case_twin() { fix_v2; perl -pi -e 's/"machineAlias": "new-mac"/"machineAlias": "new-mac",\n  "MachineId": "hand-written"/' "$CFG"; }
case_run c24-case-twin 1 fix_case_twin
has_row "ERROR|aitools config|config merge failed -- existing file left untouched|key \"MachineId\" differs only in case from the managed key \"machineId\": rename or remove it"
out_has 'key "MachineId" differs only in case from the managed key "machineId": rename or remove it'
has_json '"MachineId": "hand-written"'
if grep -q '"version": 2' "$RAWJ"; then ok "c24-case-twin: config untouched"; else bad "c24-case-twin: config changed"; fi
if ls "$H/.aitools/" | grep 'config.json.tmp' >/dev/null; then bad "c24-case-twin: temp file left"; else ok "c24-case-twin: no temp file left"; fi

# C25 audit A-11 (.sh writer only: PowerShell removes with Remove-Item; the Windows
# harness reports it as a skip): removals are checked. A failing rm (stub on PATH) on
# the validation-failure path (C15 fixture): the temp file is a counted warning before
# the footer, with rm's reason, and one WARN record (write_warn); the EXIT trap's
# failures go to detail
CASE="c25-rm-fails"
STUB="$WORK/stub-bin"
mkdir -p "$STUB"
printf '#!/bin/sh\nexit 1\n' > "$STUB/rm"
chmod +x "$STUB/rm"
fix_v2
# CASE_ENV is split on spaces: a short PATH (stub, then the dirs of bash and perl)
BASH_DIR=$(dirname "$(command -v "$BASH_BIN")")
PERL_DIR=$(dirname "$(command -v perl)")
CASE_ENV="PATH=$STUB:$BASH_DIR:$PERL_DIR:/usr/bin:/bin:/usr/sbin:/sbin"
run_writer --repos-path "$H/repos//x"
CASE_ENV=""
if [ "$RC" -eq 1 ]; then ok "$CASE: sh exit 1"; else bad "$CASE: sh exit $RC, want 1"; perl -pe 's/^/       /' "$WORK/out.txt"; fi
if grep -qF "[warn] could not remove temp file $CFG.tmp." "$WORK/out.txt"; then ok "$CASE: failed temp-file removal is a warning"
else bad "$CASE: no temp-file warning"; perl -pe 's/^/       /' "$WORK/out.txt"; fi
SUMM="$H/summary.txt"
has_row_like '^WARN\|aitools config\|could not remove temp file .*[/\\]\.aitools[/\\]config\.json\.tmp\.[0-9]+: .+$'
rows_n 1 "WARN"
log_has "[detail] cleanup: could not remove temp directory "
log_has "[detail] cleanup: could not remove temp file $CFG.tmp."
# the writer's temp directory (mktemp -d; macOS ignores TMPDIR) is left behind: remove it
LEFT=$(perl -ne 'print "$1\n" if /cleanup: could not remove temp directory (\S+)/' "$H/.aitools/logs/deploy.log" | tail -n 1)
if [ -n "$LEFT" ] && [ -d "$LEFT" ]; then rm -rf "$LEFT"; fi
reset_home

# C12 bad arguments
case_run c12-bad-arg 1 fix_nodp --bogus
has_row "ERROR|aitools config|bad arguments|Unknown option: --bogus (see --help)"

# --- Installer Step 11/12 helpers (aitools-install.sh/.ps1 "install log helpers" block) ---
# The full installer cannot run here (incident #89); its helper block is extracted
# and run against the real writer (setup-user-config.sh) under the isolated HOME. The
# .ps1 block and setup-user-config.ps1: tests/profile/test-config.ps1 (Windows).
cat > "$WORK/inst-harness.sh" <<'HARNESS'
set -euo pipefail
repo="$1"; mode="$2"; shift 2
source "$repo/scripts/aitools-lib.sh"
logging_init "aitools-install"
LOG_JSONL="$LOG_DIR/deploy.jsonl"; RUN_ID="test01"; HOST_NAME="testhost"; OS_NAME="Darwin"
block=$(perl -0777 -ne 'print $1 if /^# --- BEGIN install log helpers[^\n]*\n(.*?)^# --- END install log helpers ---/ms' "$repo/scripts/aitools-install.sh")
if [ -z "$block" ]; then printf 'no helper block\n'; exit 3; fi
eval "$block"
case "$mode" in
    abs) absolute_repos_path "$1"; printf '\n' ;;
    jsonl) jsonl_record "2026-01-01T00:00:00Z" "t" "info" "$(printf 'q"b\\t\tn\nc\001e\033[31mr\rz')" ;;
    run) run_config_writer "$repo/scripts/setup-user-config.sh" "$@"
         printf 'COUNTS errors=%s warnings=%s\n' "$ERRORS" "$WARNINGS" ;;
esac
HARNESS

# inst_run MODE [REPOS_PATH REPO_PATH] -- run the extracted helpers (abs: REPOS_PATH
# only; jsonl: none; run: both); output in $WORK/inst.out (CR and colours removed).
# INST_CWD: the current directory of the run (default $H).
inst_run() {
    local mode="$1"; shift
    RC=0
    : > "$H/summary.txt"
    local a=()
    case "$mode" in abs) a=("$1") ;; run) a=(--repos-path "$1" --repo-path "$2") ;; esac
    (cd "${INST_CWD:-$H}" && env HOME="$H" AITOOLS_LOG_DIR="$H/.aitools/logs" AITOOLS_SUMMARY_FILE="$H/summary.txt" \
        AITOOLS_PROFILE_TEST_MACHINE_ID="$ID_MAC" AITOOLS_PROFILE_TEST_HOSTNAME=nobul-mac \
        "$BASH_BIN" "$WORK/inst-harness.sh" "$REPO" "$mode" ${a[@]+"${a[@]}"} < /dev/null) > "$WORK/inst.out" 2>&1 || RC=$?
    perl -pi -e 's/\e\[[0-9;]*m//g; s/\r//g' "$WORK/inst.out"
}
inst_counts() { perl -ne 'print "$1 $2" if /^COUNTS errors=(\d+) warnings=(\d+)/' "$WORK/inst.out"; }
inst_got() { perl -ne 'print if /\S/' "$WORK/inst.out"; }
# same_path GOT WANT -- the same path, exactly (the Windows harness compares without
# regard to separators and letter case)
same_path() { [ "$1" = "$2" ]; }
jsonl_check() {  # jsonl_check -- every deploy.jsonl line is valid JSON; writes the writer's counts to jsonl.res
    local j="$H/.aitools/logs/deploy.jsonl"
    if perl -MJSON::PP -ne 'BEGIN { $n = 0; $s = 0 } $r = decode_json($_); $n++ if $r->{script} eq "setup-user-config" && $r->{level} eq "warn" && $r->{msg} !~ /^(COMPLETED|FAILED) with /; $s++ if $r->{script} eq "setup-user-config"; $f = $1 if $r->{script} eq "setup-user-config" && $r->{msg} =~ /^COMPLETED with (\d+) warning/; END { print "$s $n ", (defined $f ? $f : 0) }' "$j" > "$WORK/jsonl.res" 2> "$WORK/jsonl.err"; then
        ok "$LANG_RUN step5: deploy.jsonl lines are valid JSON"
    else
        bad "$LANG_RUN step5: deploy.jsonl has an invalid line"; perl -pe 's/^/       /' "$WORK/jsonl.err"
    fi
}

L="$LANG_RUN"
CASE="$L step3"
# Step 11: a relative answer becomes absolute (relative to the current directory)
want="$(cd "$H" && pwd -P)/repos"; want_l="$H/repos"
abs_in="/abs/repos"
root_tmp="/tmp"
inst_run abs repos
got=$(inst_got)
REL_GOT="$got"
if same_path "$got" "$want" || same_path "$got" "$want_l"; then ok "$L step3: relative 'repos' -> $got"
else bad "$L step3: relative 'repos' -> '$got', want $want_l"; fi
inst_run abs "$abs_in"
got=$(inst_got)
if [ "$got" = "$abs_in" ]; then ok "$L step3: absolute path unchanged"; else bad "$L step3: absolute -> '$got'"; fi
# normalised: ../ collapsed, and a run from / gives no double separator
inst_run abs ../home/repos
got=$(inst_got)
if same_path "$got" "$want" || same_path "$got" "$want_l"; then ok "$L step3: '../home/repos' normalised"; else bad "$L step3: '../home/repos' -> '$got'"; fi
INST_CWD="/"
inst_run abs tmp
INST_CWD=""
got=$(inst_got)
if same_path "$got" "$root_tmp"; then ok "$L step3: relative from / -> $got"; else bad "$L step3: relative from / -> '$got', want $root_tmp"; fi
# JSONL records stay valid with quotes, backslashes and control characters: the
# installers write their deploy.jsonl records through the library's jsonl_record
# (I3 G1: the installers' own jsonl_write is gone). Exactly one record must be
# written: a missing or empty file fails (it passed vacuously before)
mkdir -p "$H/.aitools/logs"
rm -f "$H/.aitools/logs/deploy.jsonl"
inst_run jsonl
JL="$H/.aitools/logs/deploy.jsonl"
if [ -s "$JL" ] && perl -MJSON::PP -ne 'BEGIN { $n = 0 } decode_json($_); $n++; END { exit($n == 1 ? 0 : 3) }' "$JL" 2> "$WORK/jsonl.err"; then ok "$L jsonl: control characters give one valid JSON record"
else bad "$L jsonl: no record, or an invalid one (exit $RC)"; perl -pe 's/^/       /' "$WORK/inst.out" "$WORK/jsonl.err"; if [ -f "$JL" ]; then perl -pe 's/^/       /' "$JL"; fi; fi

# Step 12 relays the writer: its lines reach deploy.jsonl, its warnings are counted
# by the writer only (C13 fixture: an unregistered profile warns; reference/logging.md
# 8.3: a relayed child's warnings are not added to the parent's count), and the
# relative-path regression is gone (Step 11's absolute path is accepted and
# config.json is written)
fix_unreg
rm -f "$CFG"
inst_run run "$REL_GOT" "$H/repos/aitools"   # REL_GOT: Step 11's answer for the relative 'repos'
counts=$(inst_counts)
if [ "$RC" -eq 0 ] && [ -s "$CFG" ]; then ok "$L step5: config.json written"; else bad "$L step5: rc=$RC, config missing"; perl -pe 's/^/       /' "$WORK/inst.out"; fi
jsonl_check
read -r jl_all jl_warn jl_footer < "$WORK/jsonl.res" || true  # empty result = unset, reported below
if [ "${jl_all:-0}" -gt 0 ]; then ok "$L step5: writer lines in deploy.jsonl ($jl_all)"; else bad "$L step5: no writer lines in deploy.jsonl"; fi
# the writer's own N (its footer) = its warn lines minus the footer, N > 0; the
# installer counts none of them (errors 0, warnings 0)
if [ "$counts" = "0 0" ] && [ "${jl_warn:-x}" = "${jl_footer:-y}" ] && [ "${jl_footer:-0}" -gt 0 ]; then ok "$L step5: writer warnings counted by the writer (${jl_footer}), not the installer"
else bad "$L step5: counts '$counts' (want '0 0'), writer warn lines ${jl_warn:-none}, writer footer N ${jl_footer:-none}"; perl -pe 's/^/       /' "$WORK/inst.out"; fi
if grep -q '\[setup-user-config\] \[warn\]' "$WORK/inst.out"; then ok "$L step5: writer lines shown on the console"; else bad "$L step5: writer lines not shown"; fi

# A failing writer (relative path reaching it) is one installer error
reset_home
inst_run run repos "$H/repos/aitools"
counts=$(inst_counts)
if [ "${counts% *}" = "1" ]; then ok "$L step5: failed writer = 1 error"; else bad "$L step5: failed writer counts '$counts'"; perl -pe 's/^/       /' "$WORK/inst.out"; fi
# The writer recorded its own error, so the installer's relay records none (8.3)
if perl -pe 's/\r//g' "$H/summary.txt" | grep -xF "ERROR|aitools config|bad arguments|paths must be absolute: repos (see --help)" >/dev/null; then ok "$L step5: writer ERROR row kept"
else bad "$L step5: no writer ERROR row"; perl -pe 's/^/       /' "$H/summary.txt"; fi
n=$(grep -c '^ERROR|' "$H/summary.txt") || n=0  # grep -c exits 1 on zero matches; the count is still printed
if [ "$n" -eq 1 ]; then ok "$L step5: one ERROR row (the relay adds none)"; else bad "$L step5: $n ERROR rows, want 1"; perl -pe 's/^/       /' "$H/summary.txt"; fi

printf '\n%s passed, %s failed, %s skipped (%s: %s writer)\n' "$PASS" "$FAIL" "$SKIP" "$TEST_PLATFORM" "$LANG_RUN"
if [ "$FAIL" -gt 0 ]; then exit 1; fi
exit 0
