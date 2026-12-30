#!/usr/bin/env bash
# test-deploy-harness-mdm.sh -- tests for the MDM deploy-harness that
# scripts/build-deploy.sh generates into <dotprofile>/deploy/
#
# Runs build-deploy.sh under an isolated HOME whose config.json points at a
# fixture dotprofile (a git repo in a temp directory), so the real HOME and the
# real dotprofile are never touched; the sources are this repo (read only).
# Then runs the dev path (scripts/deploy-harness) and the generated MDM path
# (a copy of deploy/ outside any repo, with a git on PATH that always fails)
# under two more isolated HOMEs and compares the results.
# Cases: build output and parse, extraction by body markers (no marker line
# copied, section 5b kept; a missing or duplicated marker fails the build and
# leaves deploy/ as it was), the payload data file (deploy-harness.payload),
# the size gate (each script over the Intune limit is one detail line with its
# fix hint in the build's deploy.log, one WARN per exceeded limit, and the build
# passes; a forced case pads the fixture dotprofile so a .sh goes over 1 MB),
# cursor header port and step 4
# (MDM), no adopt target in MDM, shared rules embedded and dotprofile rules and
# skills not (not harness sources, commander 2026-11-06; skills manifest same
# as dev), first run / rerun / edit / dry run equivalence
# (trees, exec bits, summary rows, exit codes), no git needed at run time,
# --help, config.json: a fresh HOME (no bootstrap) skips the writer with OK
# "config.json" "n/a (no bootstrap)" and exit 0, the dev path calls the
# writer, --skip-config / -SkipConfig skip it (dev and MDM); a damaged payload
# (whole-file checksum), a damaged record, a malformed record, a missing
# payload, a truncated script (.sh), a dotprofile rule named like a project
# rule (not a source: no conflict, same rows as dev), build from a non-git
# dotprofile (pre-push step 7's git-archive copy) gives the same output.
# Probe files: this repo's shared/rules/scratch.md and tool-ops.md.
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness builds with build-deploy.sh and runs the generated and dev
# deploy-harness.sh on macOS/Linux, and refuses Windows; Windows (build-deploy.sh
# in Git Bash, deploy-harness.ps1 + deploy-harness.payload with native pwsh) is
# tested by tests/deploy-harness-mdm/test-deploy-harness-mdm.ps1. Dev and MDM
# are compared on the same machine in the same language; parity between the
# languages: the normalized summary rows of the equivalence and config.json
# runs must equal tests/deploy-harness-mdm/golden/ (tests/lib/platform-lib.sh
# golden_match); AITOOLS_TEST_UPDATE_GOLDEN=1 on macOS/Linux rewrites them.
# Needs node, perl, git; python3 for the pty case. AITOOLS_TEST_BASH picks the
# bash that runs build-deploy.sh and the .sh scripts (default: bash). KEEP_TMP=1
# keeps the temp directory. Exit 1 if any case fails.
#
# Usage: bash tests/deploy-harness-mdm/test-deploy-harness-mdm.sh [--bash-only] [--help]
#   --bash-only  accepted for compatibility: the harness always runs only .sh

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment), so neither a uname shim
# on PATH nor an exported OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/deploy-harness-mdm/test-deploy-harness-mdm.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/deploy-harness-mdm/test-deploy-harness-mdm.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'print if $. >= 2 && $. <= 46' "$0"
    exit 0
fi
if [ "${1:-}" = "--bash-only" ]; then shift; fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/platform-lib.sh
. "$ROOT/tests/lib/platform-lib.sh"
TB="${AITOOLS_TEST_BASH:-bash}"
TMP_ROOT="$(mktemp -d)"
# KEEP_TMP=1 keeps the temp directory (printed at the end) for debugging.
if [ "${KEEP_TMP:-}" = "1" ]; then
    trap 'printf "kept: %s\n" "$TMP_ROOT"' EXIT
else
    trap 'rm -rf "$TMP_ROOT"' EXIT
fi
GOLDEN_DIR="$ROOT/tests/deploy-harness-mdm/golden"
GOLDEN_TMP="$TMP_ROOT"
LANG_RUN=sh   # the language under test (the .ps1 scripts: the .ps1 harness)
EXT=sh        # the generated / dev script run here: deploy-harness.$EXT

PASS=0
FAIL=0
SKIP=0
OUT=""

check() {  # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"; PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1))
        if [ -n "$OUT" ] && [ -f "$OUT" ]; then
            perl -pe 's/\e\[[0-9;?]*[A-Za-z]//g; s/\r//g; s/^/      | /' "$OUT" | tail -n 20
        fi
    fi
}

for t in node perl git; do
    if ! command -v "$t" >/dev/null 2>&1; then
        printf 'SKIP all cases (%s not found)\n' "$t"
        exit 0
    fi
done

gitc() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

DOT="$TMP_ROOT/dot"
mkdir -p "$DOT/claude/rules" "$DOT/claude/skills/dskill/ref"
printf 'user rule one\n' > "$DOT/claude/rules/user1.md"
printf 'user rule two\n' > "$DOT/claude/rules/user2.md"
printf 'dotprofile skill\n' > "$DOT/claude/skills/dskill/SKILL.md"
printf 'dotprofile skill ref\n' > "$DOT/claude/skills/dskill/ref/r.md"
git -C "$DOT" init -q
gitc -C "$DOT" add -A
gitc -C "$DOT" commit -q -m fixture
# Probe rules: deployed from this repo's shared/rules (the dotprofile rules and
# skills above are not harness sources and must never be embedded or deployed)
P1="$ROOT/shared/rules/scratch.md"
P2="$ROOT/shared/rules/tool-ops.md"

# write_config HOME_DIR -- bootstrap config.json (the same paths for the build
# and the scripts under test)
write_config() {
    mkdir -p "$1/.aitools"
    printf '{\n  "version": 3,\n  "reposPath": "%s",\n  "repoPath": "%s",\n  "userRepoPath": "%s"\n}\n' \
        "$TMP_ROOT" "$ROOT" "$DOT" > "$1/.aitools/config.json"
}

# run_build HOME_DIR DOTPROFILE BUILD_SCRIPT -- one build-deploy.sh run, output to
# $OUT. The build resolves the dotprofile from the isolated config.json.
# (DOTPROFILE is the dotprofile that config.json names.) Its deploy.log goes to
# HOME_DIR/logs and its run summary records to HOME_DIR/build.summary, so the
# checks can read both.
run_build() {
    env -u AITOOLS_USER_REPO_PATH HOME="$1" AITOOLS_LOG_DIR="$1/logs" AITOOLS_SUMMARY_FILE="$1/build.summary" \
        "$TB" "$3" > "$OUT" 2>&1
}

# build NAME -- build-deploy.sh into $DOT/deploy, then copy deploy/ to $TMP_ROOT/NAME
build() {
    local hb="$TMP_ROOT/home-build-$1"
    write_config "$hb"
    OUT="$TMP_ROOT/build-$1.out"
    run_build "$hb" "$DOT" "$ROOT/scripts/build-deploy.sh"
    echo $? > "$TMP_ROOT/build-$1.rc"
    rm -rf "$TMP_ROOT/$1"
    mkdir -p "$TMP_ROOT/$1"
    if [ -d "$DOT/deploy" ]; then cp -Rp "$DOT/deploy" "$TMP_ROOT/$1/deploy"; fi
}

# Failing git for the MDM runs: the MDM path must not need git. One exception:
# the terminal review menu displays its diff with `git diff --no-index` (#81);
# without git it shows "(diff unavailable)" and the menu still works.
mkdir -p "$TMP_ROOT/fakegit"
printf '#!/bin/sh\necho "$*" >> "%s/fakegit.calls"\nexit 99\n' "$TMP_ROOT" > "$TMP_ROOT/fakegit/git"
chmod +x "$TMP_ROOT/fakegit/git"

# run_script SCRIPT HOME SUMMARY LOGDIR FAKEGIT(0|1) ARGS... -- one run of
# SCRIPT.sh (a deploy-harness, SCRIPT without extension), non-interactive;
# console output to $OUT, exit code to $OUT.rc. CRs are removed from the
# summary and the output afterwards. PS_TMPDIR: the temp root (TMPDIR) for
# the MDM stage directory.
run_script() {
    local script="$1" h="$2" sum="$3" logs="$4" fg="$5"; shift 5
    local path="$PATH"
    [ "$fg" = 1 ] && path="$TMP_ROOT/fakegit:$PATH"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN HOME="$h" PATH="$path" AITOOLS_LOG_DIR="$logs" \
        AITOOLS_SUMMARY_FILE="$sum" TMPDIR="${PS_TMPDIR:-${TMPDIR:-/tmp}}" \
        "$TB" "$script.sh" "$@" < /dev/null > "$OUT" 2>&1
    echo $? > "$OUT.rc"
    if [ -f "$sum" ]; then perl -pi -e 's/\r//g' "$sum"; fi
    perl -pi -e 's/\r//g' "$OUT"
}

# run SIDE NAME ARGS... -- SIDE dev|mdm, NAME = case dir; HOME = $TMP_ROOT/NAME-SIDE
run() {
    local side="$1" name="$2" h s; shift 2
    h="$TMP_ROOT/$name-$side"
    [ -f "$h/.aitools/config.json" ] || write_config "$h"
    OUT="$TMP_ROOT/$name-$side.out"
    : > "$TMP_ROOT/$name-$side.summary"
    if [ "$side" = dev ]; then
        s="$ROOT/scripts/deploy-harness"
        run_script "$s" "$h" "$TMP_ROOT/$name-$side.summary" "$h/logs" 0 "$@"
    else
        s="$TMP_ROOT/$BUILD/deploy/deploy-harness"
        run_script "$s" "$h" "$TMP_ROOT/$name-$side.summary" "$h/logs" 1 "$@"
    fi
    cp "$OUT.rc" "$TMP_ROOT/$name-$side.rc"
}

rc_of() { cat "$TMP_ROOT/$1.rc"; }
same_rc() { [ "$(rc_of "$1-dev")" = "$(rc_of "$1-mdm")" ]; }
# home_rows SUMMARY -- the summary file's rows with the case's isolated HOME
# (SUMMARY without .summary: $TMP_ROOT/NAME-SIDE) written as <HOME>: a warning
# that names a deployed file (the non-interactive overwrite) holds its HOME,
# which differs between the dev and MDM runs and between runs
home_rows() { HOMEDIR="${1%.summary}" perl -pe 's/\r//g; s/\Q$ENV{HOMEDIR}\E/<HOME>/g' "$1"; }
same_summary() { cmp -s <(home_rows "$TMP_ROOT/$1-dev.summary") <(home_rows "$TMP_ROOT/$1-mdm.summary"); }
row() { grep -qxF "$2" "$TMP_ROOT/$1.summary"; }
same_trees() {  # same_trees NAME -- harness directories (incl. instructions) and exec bits identical
    local k a="$TMP_ROOT/$1-dev/.aitools" b="$TMP_ROOT/$1-mdm/.aitools"
    for k in reference registries hooks rules skills antigravity bin instructions; do
        diff -r -x '*.bak.*' "$a/$k" "$b/$k" > /dev/null 2>&1 || return 1
    done
    [ "$(cd "$a" && find reference registries hooks rules skills antigravity bin instructions -type f -perm -u+x | LC_ALL=C sort)" = \
      "$(cd "$b" && find reference registries hooks rules skills antigravity bin instructions -type f -perm -u+x | LC_ALL=C sort)" ]
}
no_fake_git() { [ ! -s "$TMP_ROOT/fakegit.calls" ]; }
# Every recorded call is the review display's `git ... diff --no-index` (#81)
only_review_diff_git() {
    [ ! -s "$TMP_ROOT/fakegit.calls" ] || ! perl -pe 's/\r//g' "$TMP_ROOT/fakegit.calls" | grep -v -e ' diff --no-index ' >/dev/null
}
# rows_golden FILE OUT -- summary rows for the cross-language golden: order-free,
# the case's HOME written as <HOME> (home_rows), the temp root as <TMP> (the
# resolver's "profile.json not found in <dp>" names the fixture dotprofile),
# then every number replaced by N (file counts follow this repo's sources)
rows_golden() { home_rows "$1" | TMPR="$TMP_ROOT" perl -pe 's/\Q$ENV{TMPR}\E/<TMP>/g; s/\d+/N/g' | LC_ALL=C sort > "$2"; }
# set_payload_sha DIR -- write the sha256 of DIR/deploy-harness.payload into the
# generated deploy-harness.sh (after a payload edit)
set_payload_sha() {
    local sha
    sha=$(perl -MDigest::SHA=sha256_hex -0777 -ne 's/\r//g; print sha256_hex($_)' "$1/deploy-harness.payload")
    perl -i -pe "s/^MDM_PAYLOAD_SHA256=.*/MDM_PAYLOAD_SHA256=$sha/" "$1/deploy-harness.sh"
}

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
BUILD=b1
build b1
G="$TMP_ROOT/b1/deploy"
# Exit 0 alone is not a build: a skipped build ("No dotprofile found") exits 0 too.
check "build: exit 0, not skipped" "[ \"\$(rc_of build-b1)\" = 0 ] && ! grep -q 'deploy build skipped' '$TMP_ROOT/build-b1.out'"
check "build: deploy-harness.sh/.ps1 and the config writer bundle generated" \
    "[ -f '$G/deploy-harness.sh' ] && [ -f '$G/deploy-harness.ps1' ] && [ -f '$G/setup-user-config.sh' ] && [ -f '$G/setup-user-config.ps1' ] && [ -f '$G/aitools-profile.sh' ] && [ -f '$G/aitools-profile.ps1' ] && [ -f '$G/aitools-json.pl' ] && [ -f '$G/aitools-json.ps1' ]"
check "build: the generated .sh scripts are executable" "[ -x '$G/deploy-harness.sh' ] && [ -x '$G/setup-user-config.sh' ]"
check "MDM parse: bash -n deploy-harness.sh" "'$TB' -n '$G/deploy-harness.sh'"
check "cursor (MDM): step 4 once in .sh and .ps1" \
    "[ \"\$(grep -c 'Step 4: Cursor user rules' '$G/setup-user-cursor.sh')\" = 1 ] && [ \"\$(grep -c 'Step 4: Cursor user rules' '$G/setup-user-cursor.ps1')\" = 1 ]"
check "cursor (MDM): header ported from the source (both six things, rules scope)" \
    "grep -q '^# Does six things:' '$G/setup-user-cursor.sh' && grep -q '^# Does six things:' '$G/setup-user-cursor.ps1' && grep -q 'Managed: one <name>.mdc per' '$G/setup-user-cursor.sh' && grep -q 'Managed: one <name>.mdc per' '$G/setup-user-cursor.ps1' && ! grep -q 'Does three things' '$G/setup-user-cursor.sh'"
check "MDM: no adopt target (.sh and .ps1)" \
    "grep -qF '\"\$TOOL\" \"\$item\" \"\"  # MDM' '$G/deploy-harness.sh' && ! grep -qF '\"\$item\" \"\$src\"' '$G/deploy-harness.sh' && grep -qF -- '-AdoptPath \"\"  # MDM' '$G/deploy-harness.ps1' && ! grep -qF -- '-AdoptPath \$p.Src' '$G/deploy-harness.ps1'"
check "MDM: shared rules embedded (payload record)" \
    "perl -ne '\$f = 1 if /^aitools\\/shared\\/rules\\/scratch\\.md\\t0\\t\\d+\\t[0-9a-f]{64}\$/; END { exit(\$f ? 0 : 1) }' '$G/deploy-harness.payload'"
check "MDM: shared/claude-shared.md embedded (payload record)" \
    "perl -ne '\$f = 1 if /^aitools\\/shared\\/claude-shared\\.md\\t0\\t\\d+\\t[0-9a-f]{64}\$/; END { exit(\$f ? 0 : 1) }' '$G/deploy-harness.payload'"
check "MDM: no dotprofile, .claude/hooks, .claude/rules or .claude/skills record in the payload" \
    "! grep -qE '^(dotprofile/|aitools/\\.claude/(hooks|rules|skills)/)' '$G/deploy-harness.payload'"
check "payload: data file beside the scripts, none inline" \
    "[ -f '$G/deploy-harness.payload' ] && ! grep -q '^mdm_unpack ' '$G/deploy-harness.sh' && ! grep -q '^Expand-MdmPayload ' '$G/deploy-harness.ps1' && grep -q '^MDM_PAYLOAD_SHA256=[0-9a-f]\{64\}$' '$G/deploy-harness.sh'"
# size_gate_warned DIR OUT LOG [SUMMARY] -- every generated .ps1 (200000) / .sh
# (1000000) at or over its Intune limit has its line and fix hint once as a
# detail line in the build's deploy.log (LOG), and none in the build output (OUT);
# one under it has neither (FX-12: WARN, not a build FAIL). Each over-limit line
# carries its fix hint (deploy-harness: the payload; the others: FX-35). The
# build output has one warning per exceeded limit, with the count of scripts
# over it, and none for a limit nothing exceeds; "ready for MDM deployment" is
# printed only when none is over. SUMMARY (the build's run summary file): one
# WARN record per exceeded limit and no per-script record. SIZE_GATE_OVER_PS1
# and SIZE_GATE_OVER_SH are set to the number of over-limit scripts found.
SIZE_GATE_OVER_PS1=0
SIZE_GATE_OVER_SH=0
size_gate_warned() {
    local f n max sz line hint over_ps1=0 over_sh=0 lim cnt
    for f in "$1"/*.ps1 "$1"/*.sh; do
        [ -f "$f" ] || continue
        n="${f##*/}"
        case "$n" in *.ps1) max=200000 ;; *) max=1000000 ;; esac
        # a wc failure must fail the check, not read as 0 bytes (under the limit)
        sz=$(wc -c < "$f") || return 1
        sz=$((sz + 0))
        case "$n" in
            deploy-harness.*) hint="move content to deploy-harness.payload" ;;
            *)                hint="see FX-35 (inlined lib)" ;;
        esac
        line="deploy/$n is $sz bytes, over the Intune script limit ($max) -- $hint"
        if [ "$sz" -ge "$max" ]; then
            [ "$(grep -F -- '[detail]' "$3" | grep -cF -- "$line")" = 1 ] || return 1
            if grep -F -- '[warn]' "$2" | grep -F -- "$line" >/dev/null; then return 1; fi
            case "$n" in *.ps1) over_ps1=$((over_ps1 + 1)) ;; *) over_sh=$((over_sh + 1)) ;; esac
        else
            if grep -F -- "[detail] deploy/$n is " "$3" | grep -F "over the Intune script limit" >/dev/null; then
                return 1
            fi
        fi
    done
    SIZE_GATE_OVER_PS1=$over_ps1
    SIZE_GATE_OVER_SH=$over_sh
    for lim in 200000 1000000; do
        if [ "$lim" = 200000 ]; then cnt=$over_ps1; else cnt=$over_sh; fi
        if [ "$cnt" -gt 0 ]; then
            grep -qF -- "[warn] $cnt generated script(s) over the Intune script limit ($lim)" "$2" || return 1
            if [ -n "${4:-}" ]; then
                grep -qxF -- "WARN|build-deploy|$cnt generated script(s) over the Intune script limit ($lim)" "$4" || return 1
            fi
        else
            ! grep -qF -- "generated script(s) over the Intune script limit ($lim)" "$2" || return 1
        fi
    done
    if [ -n "${4:-}" ]; then
        [ "$(grep -c 'over the Intune script limit' "$4")" = "$(( (over_ps1 > 0) + (over_sh > 0) ))" ] || return 1
    fi
    if [ $((over_ps1 + over_sh)) -gt 0 ]; then
        ! grep -qF 'ready for MDM deployment' "$2" || return 1
    else
        grep -qF 'Scripts are self-contained and ready for MDM deployment' "$2" || return 1
        ! grep -qF 'generated script(s) over the Intune script limit' "$2" || return 1
    fi
}
check "size gate: a generated script over its Intune limit is a WARN (one record per limit), not a build failure (FX-12)" \
    "[ \"\$(rc_of build-b1)\" = 0 ] && size_gate_warned '$G' '$TMP_ROOT/build-b1.out' '$TMP_ROOT/home-build-b1/logs/deploy.log' '$TMP_ROOT/home-build-b1/build.summary'"

# Forced over-limit case, independent of the real script sizes: a copy of the
# fixture dotprofile whose claude/CLAUDE.md template is padded by ~1.2 MB.
# build-deploy embeds that template in the generated setup-user-claude.sh (the
# fallback template), so that .sh is over 1 MB. (Dotprofile rules are no
# longer embedded there since the rules fan-out, FO-3: they reach endpoints
# through deploy-harness.) If the gate were removed or stopped measuring .sh
# files, there would be no WARN and this check fails.
DOT_BIG="$TMP_ROOT/dot-big"
cp -Rp "$DOT" "$DOT_BIG"
rm -rf "$DOT_BIG/deploy"
mkdir -p "$DOT_BIG/claude"
perl -e 'print "\n## Padding (size-gate test)\n\n"; print "x" x 99, "\n" for 1 .. 12000' >> "$DOT_BIG/claude/CLAUDE.md"
gitc -C "$DOT_BIG" add -A
gitc -C "$DOT_BIG" commit -q -m padding
HB_BIG="$TMP_ROOT/home-build-big"
mkdir -p "$HB_BIG/.aitools"
printf '{\n  "version": 3,\n  "reposPath": "%s",\n  "repoPath": "%s",\n  "userRepoPath": "%s"\n}\n' \
    "$TMP_ROOT" "$ROOT" "$DOT_BIG" > "$HB_BIG/.aitools/config.json"
OUT="$TMP_ROOT/build-big.out"
run_build "$HB_BIG" "$DOT_BIG" "$ROOT/scripts/build-deploy.sh"
echo $? > "$TMP_ROOT/build-big.rc"
big_sh_over() {
    local sz
    sz=$(wc -c < "$DOT_BIG/deploy/setup-user-claude.sh") || return 1
    [ "$((sz + 0))" -ge 1000000 ] || return 1
    size_gate_warned "$DOT_BIG/deploy" "$OUT" "$HB_BIG/logs/deploy.log" "$HB_BIG/build.summary" || return 1
    [ "$SIZE_GATE_OVER_SH" -ge 1 ]
}
check "size gate (forced): a .sh padded over 1 MB is a WARN with the FX-35 hint, build exit 0" \
    "[ \"\$(rc_of build-big)\" = 0 ] && big_sh_over"
OUT=""
check "payload: the scripts' sha256 (.sh and .ps1) is the payload's (CRs removed)" \
    "[ -f '$G/deploy-harness.payload' ] && [ -n \"\$(perl -ne 'print \$1 if /^MDM_PAYLOAD_SHA256=(\\S+)/' '$G/deploy-harness.sh')\" ] && [ \"\$(perl -MDigest::SHA=sha256_hex -0777 -ne 's/\\r//g; print sha256_hex(\$_)' '$G/deploy-harness.payload')\" = \"\$(perl -ne 'print \$1 if /^MDM_PAYLOAD_SHA256=(\\S+)/' '$G/deploy-harness.sh')\" ] && [ \"\$(perl -ne 'print \$1 if /^MDM_PAYLOAD_SHA256=(\\S+)/' '$G/deploy-harness.sh')\" = \"\$(perl -ne 'print \$1 if /^\\\$mdmPayloadSha256 = \"([0-9a-f]+)\"/' '$G/deploy-harness.ps1')\" ]"
check "markers: no marker line copied into the MDM scripts" \
    "[ -f '$G/deploy-harness.sh' ] && [ -f '$G/deploy-harness.ps1' ] && ! grep -qE '^# --- (BEGIN|END) (scope|body|config bootstrap check|source setup) ' '$G/deploy-harness.sh' && ! grep -qE '^# --- (BEGIN|END) (scope|body|config bootstrap check|source setup) ' '$G/deploy-harness.ps1'"
check "markers: sections 1, 3 and 5b extracted, section 2 replaced, scope in the header" \
    "( for f in '$G/deploy-harness.sh' '$G/deploy-harness.ps1'; do grep -q '^# 1\\. config.json' \"\$f\" && grep -q '^# 3\\. The seven directories' \"\$f\" && grep -q '^# 5b\\. Rules manifest' \"\$f\" && grep -q '^# 2\\. (MDM) Embedded sources' \"\$f\" && ! grep -q '^# 2\\. Sources' \"\$f\" && grep -q '^# Managed (' \"\$f\" || exit 1; done )"
check "markers: MDM bootstrap check replaced the dev comment" \
    "grep -qF 'SKIP_CONFIG=\"no bootstrap\"' '$G/deploy-harness.sh' && grep -qF '\$configSkip = \"no bootstrap\"' '$G/deploy-harness.ps1' && ! grep -q 'Dev path: aitools-install writes the bootstrap keys' '$G/deploy-harness.sh'"

# ---------------------------------------------------------------------------
# Equivalence: first run, rerun, edit, dry run (dev vs MDM, language under test)
# ---------------------------------------------------------------------------
run dev eq
run mdm eq
check "first run: dev exit 0, MDM same exit code" "[ \"\$(rc_of eq-dev)\" = 0 ] && same_rc eq"
check "first run: same seven directories and exec bits" "same_trees eq"
check "first run: same summary rows" "same_summary eq"
rows_golden "$TMP_ROOT/eq-mdm.summary" "$TMP_ROOT/eq-first.rows"
check "first run parity: MDM summary rows (numbers as N) match golden (sh and ps1 share it)" "golden_match eq-first.rows '$TMP_ROOT/eq-first.rows'"
check "first run: config.json written by the MDM writer, same as dev" "cmp -s '$TMP_ROOT/eq-dev/.aitools/config.json' '$TMP_ROOT/eq-mdm/.aitools/config.json'"
check "first run: shared rule deployed by MDM" "cmp -s '$P1' '$TMP_ROOT/eq-mdm/.aitools/rules/scratch.md'"
check "first run: dotprofile rules and skills deployed by neither path" \
    "[ ! -e '$TMP_ROOT/eq-mdm/.aitools/rules/user1.md' ] && [ ! -e '$TMP_ROOT/eq-dev/.aitools/rules/user1.md' ] && [ ! -e '$TMP_ROOT/eq-mdm/.aitools/skills/dskill' ] && [ ! -e '$TMP_ROOT/eq-dev/.aitools/skills/dskill' ]"
check "first run: manifests written by MDM, same as dev, shared sources only" \
    "cmp -s '$TMP_ROOT/eq-dev/.aitools/skills/.aitools-skills-manifest' '$TMP_ROOT/eq-mdm/.aitools/skills/.aitools-skills-manifest' && cmp -s '$TMP_ROOT/eq-dev/.aitools/rules/.aitools-rules-manifest' '$TMP_ROOT/eq-mdm/.aitools/rules/.aitools-rules-manifest' && cmp -s '$TMP_ROOT/eq-dev/.aitools/hooks/.aitools-hooks-manifest' '$TMP_ROOT/eq-mdm/.aitools/hooks/.aitools-hooks-manifest' && perl -ne '\$bad = 1 if !/^#/ && !/\\tshared\\r?\$/; END { exit(\$bad ? 1 : 0) }' '$TMP_ROOT/eq-mdm/.aitools/skills/.aitools-skills-manifest' '$TMP_ROOT/eq-mdm/.aitools/rules/.aitools-rules-manifest' && perl -ne '\$bad = 1 if !/^#/ && !/\\tshared\\/hooks\\r?\$/; END { exit(\$bad ? 1 : 0) }' '$TMP_ROOT/eq-mdm/.aitools/hooks/.aitools-hooks-manifest'"
check "first run: ait-harvest.py deployed to bin by dev and MDM" \
    "cmp -s '$ROOT/scripts/ait-harvest.py' '$TMP_ROOT/eq-dev/.aitools/bin/ait-harvest.py' && cmp -s '$ROOT/scripts/ait-harvest.py' '$TMP_ROOT/eq-mdm/.aitools/bin/ait-harvest.py'"
check "first run: register-hooks.py deployed to bin by dev and MDM" \
    "cmp -s '$ROOT/scripts/register-hooks.py' '$TMP_ROOT/eq-dev/.aitools/bin/register-hooks.py' && cmp -s '$ROOT/scripts/register-hooks.py' '$TMP_ROOT/eq-mdm/.aitools/bin/register-hooks.py'"
check "first run: instructions/USER.md staged identically by dev and MDM" \
    "[ -f '$TMP_ROOT/eq-dev/.aitools/instructions/USER.md' ] && cmp -s '$TMP_ROOT/eq-dev/.aitools/instructions/USER.md' '$TMP_ROOT/eq-mdm/.aitools/instructions/USER.md' && grep -qxF '## Machine-Specific' '$TMP_ROOT/eq-mdm/.aitools/instructions/USER.md'"
check "first run: MDM needed no git" "no_fake_git"
run dev eq
run mdm eq
check "rerun: everything verified, same rows" "grep -q '^OK|harness files|[0-9]* verified$' '$TMP_ROOT/eq-mdm.summary' && same_summary eq && same_rc eq"
printf 'local edit\n' > "$TMP_ROOT/eq-dev/.aitools/rules/tool-ops.md"
printf 'local edit\n' > "$TMP_ROOT/eq-mdm/.aitools/rules/tool-ops.md"
run dev eq
run mdm eq
# The status stays OK; the non-interactive overwrite of the local edit is its
# own warning, recorded by the library (reference/logging.md 8.3: "local edits
# overwritten in a non-interactive run"); the dev path does the same (next check).
check "edit then rerun (non-interactive): source wins in MDM, 1 updated, overwrite warning" \
    "cmp -s '$P2' '$TMP_ROOT/eq-mdm/.aitools/rules/tool-ops.md' && grep -q '^OK|harness files|1 updated' '$TMP_ROOT/eq-mdm.summary' && row eq-mdm 'WARN|harness files|local edits overwritten (non-interactive run, backup kept): $TMP_ROOT/eq-mdm/.aitools/rules/tool-ops.md'"
check "edit then rerun: same rows (each side's HOME as <HOME>) and files as dev" "same_summary eq && same_trees eq"
if ! same_summary eq; then diff <(home_rows "$TMP_ROOT/eq-dev.summary") <(home_rows "$TMP_ROOT/eq-mdm.summary") | perl -pe 's/^/      | /'; fi
rows_golden "$TMP_ROOT/eq-mdm.summary" "$TMP_ROOT/eq-edit.rows"
check "edit then rerun parity: MDM summary rows (numbers as N) match golden" "golden_match eq-edit.rows '$TMP_ROOT/eq-edit.rows'"

PTY="$ROOT/tests/managed-files/pty-run.py"
HAVE_PTY=true
command -v python3 >/dev/null 2>&1 || HAVE_PTY=false
[ -f "$PTY" ] || HAVE_PTY=false
if $HAVE_PTY; then
    printf 'local edit\n' > "$TMP_ROOT/eq-mdm/.aitools/rules/scratch.md"
    OUT="$TMP_ROOT/pty-mdm.out"
    : > "$TMP_ROOT/pty-mdm.summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN HOME="$TMP_ROOT/eq-mdm" PATH="$TMP_ROOT/fakegit:$PATH" \
        AITOOLS_LOG_DIR="$TMP_ROOT/eq-mdm/logs" AITOOLS_SUMMARY_FILE="$TMP_ROOT/pty-mdm.summary" \
        python3 "$PTY" --input 's\n' --log "$OUT" -- "$TB" "$TMP_ROOT/b1/deploy/deploy-harness.sh"
    echo $? > "$TMP_ROOT/pty-mdm.rc"
    perl -pi -e 's/\r//g' "$TMP_ROOT/pty-mdm.summary"
    perl -pe 's/\e\[[0-9;?]*[A-Za-z]//g; s/\r//g' "$OUT" > "$OUT.plain"
    # The skip is one warning, recorded by the library (logging.md 8.2), and
    # counted in the OK status.
    check "terminal review (MDM): overwrite offered, adopt and merge not; skip keeps LOCAL" \
        "[ \"\$(rc_of pty-mdm)\" = 0 ] && grep -q '\[o\]verwrite' '$OUT.plain' && ! grep -q '\[a\]ccept & adopt' '$OUT.plain' && ! grep -q '\[m\]erge & adopt' '$OUT.plain' && grep -qx 'local edit' '$TMP_ROOT/eq-mdm/.aitools/rules/scratch.md' && row pty-mdm 'WARN|harness files|skipped at review, local differs from source: rules/scratch.md' && [ \"\$(grep -c '^WARN|harness files|skipped at review, ' '$TMP_ROOT/pty-mdm.summary')\" = 1 ] && grep -q '^OK|harness files|1 skipped, [0-9]* verified\$' '$TMP_ROOT/pty-mdm.summary'"
    check "terminal review (MDM) without git: diff unavailable, menu still shown" \
        "grep -q 'diff unavailable' '$OUT.plain' && grep -q '\[o\]verwrite' '$OUT.plain'"
else
    printf 'SKIP terminal review case (no pseudo-terminal: python3 missing)\n'; SKIP=$((SKIP + 1))
fi

run dev dry --dry-run
run mdm dry --dry-run
check "dry run: same rows, nothing deployed" \
    "same_summary dry && same_rc dry && grep -q '^OK|harness files|dry-run: [0-9]* create, 0 update$' '$TMP_ROOT/dry-mdm.summary' && [ ! -e '$TMP_ROOT/dry-mdm/.aitools/rules' ]"
run mdm help --help
check "--help: exit 0, MDM header, nothing deployed" \
    "[ \"\$(rc_of help-mdm)\" = 0 ] && grep -q 'MDM path of scripts/deploy-harness.$EXT' '$TMP_ROOT/help-mdm.out' && [ ! -e '$TMP_ROOT/help-mdm/.aitools/rules' ]"
check "runs: MDM called git only to display the review diff" "only_review_diff_git"

# ---------------------------------------------------------------------------
# config.json (HARNESS Q3, --skip-config): one code path, OK "config.json" n/a rows
# ---------------------------------------------------------------------------
# A copy of deploy/ whose writer is a stub that records each call (one LF line).
mkdir -p "$TMP_ROOT/stub/deploy"
cp -Rp "$TMP_ROOT/b1/deploy/." "$TMP_ROOT/stub/deploy/"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/writer.calls"\nexit 0\n' "$TMP_ROOT" > "$TMP_ROOT/stub/deploy/setup-user-config.sh"
chmod +x "$TMP_ROOT/stub/deploy/setup-user-config.sh"
writer_calls() { if [ -f "$TMP_ROOT/writer.calls" ]; then perl -ne '$n++; END { print $n + 0 }' "$TMP_ROOT/writer.calls"; else echo 0; fi; }
# run_fresh NAME ARGS... -- the stub MDM copy under a HOME with no ~/.aitools at all
run_fresh() {
    local name="$1" h; shift
    h="$TMP_ROOT/$name-mdm"
    OUT="$TMP_ROOT/$name-mdm.out"
    : > "$TMP_ROOT/$name-mdm.summary"
    run_script "$TMP_ROOT/stub/deploy/deploy-harness" "$h" "$TMP_ROOT/$name-mdm.summary" "$TMP_ROOT/$name-logs" 1 "$@"
    cp "$OUT.rc" "$TMP_ROOT/$name-mdm.rc"
}
rm -f "$TMP_ROOT/writer.calls"
run_fresh fresh
check "fresh HOME (MDM, no bootstrap): exit 0, OK config.json n/a row, no ERROR row" \
    "[ \"\$(rc_of fresh-mdm)\" = 0 ] && row fresh-mdm 'OK|config.json|n/a (no bootstrap)' && ! grep -q '^ERROR|' '$TMP_ROOT/fresh-mdm.summary'"
check "fresh HOME (MDM): writer not called, harness files deployed" \
    "[ \"\$(writer_calls)\" = 0 ] && cmp -s '$P1' '$TMP_ROOT/fresh-mdm/.aitools/rules/scratch.md' && [ -f '$TMP_ROOT/fresh-mdm/.aitools/instructions/USER.md' ] && grep -qxF '## Machine-Specific' '$TMP_ROOT/fresh-mdm/.aitools/instructions/USER.md' && grep -q '^OK|harness files|[0-9]* added' '$TMP_ROOT/fresh-mdm.summary' && [ ! -e '$TMP_ROOT/fresh-mdm/.aitools/config.json' ]"
rows_golden "$TMP_ROOT/fresh-mdm.summary" "$TMP_ROOT/fresh.rows"
check "fresh HOME parity: summary rows (numbers as N) match golden" "golden_match fresh.rows '$TMP_ROOT/fresh.rows'"
# Only one bootstrap key: still no bootstrap
mkdir -p "$TMP_ROOT/half-mdm/.aitools"
printf '{\n  "version": 3,\n  "reposPath": "%s"\n}\n' "$TMP_ROOT" > "$TMP_ROOT/half-mdm/.aitools/config.json"
run_fresh half
check "MDM, config.json without repoPath: n/a (no bootstrap), writer not called" \
    "[ \"\$(rc_of half-mdm)\" = 0 ] && row half-mdm 'OK|config.json|n/a (no bootstrap)' && [ \"\$(writer_calls)\" = 0 ]"
# Bootstrap present: the MDM writer runs
mkdir -p "$TMP_ROOT/boot-mdm"
write_config "$TMP_ROOT/boot-mdm"
run_fresh boot
check "MDM with bootstrap keys: writer called once, no n/a row" \
    "[ \"\$(rc_of boot-mdm)\" = 0 ] && [ \"\$(writer_calls)\" = 1 ] && ! grep -q '^OK|config.json|' '$TMP_ROOT/boot-mdm.summary'"
rm -f "$TMP_ROOT/writer.calls"
run_fresh skipm --skip-config
check "--skip-config (MDM, fresh HOME): n/a (written by installer) wins, writer not called" \
    "[ \"\$(rc_of skipm-mdm)\" = 0 ] && row skipm-mdm 'OK|config.json|n/a (written by installer)' && ! grep -q 'no bootstrap' '$TMP_ROOT/skipm-mdm.summary' && [ \"\$(writer_calls)\" = 0 ]"
check "dev path: the writer ran (its own rows), no config.json n/a row" \
    "grep -q '^[A-Z]*|aitools config|' '$TMP_ROOT/eq-dev.summary' && ! grep -q '|config.json|' '$TMP_ROOT/eq-dev.summary'"
run dev skipd --skip-config
cp "$TMP_ROOT/skipd-dev/.aitools/config.json" "$TMP_ROOT/skipd-config.before"
run dev skipd --skip-config
check "--skip-config (dev): exit 0, OK config.json n/a (written by installer), writer not run" \
    "[ \"\$(rc_of skipd-dev)\" = 0 ] && row skipd-dev 'OK|config.json|n/a (written by installer)' && ! grep -q '|aitools config|' '$TMP_ROOT/skipd-dev.summary' && cmp -s '$TMP_ROOT/skipd-config.before' '$TMP_ROOT/skipd-dev/.aitools/config.json' && ! grep -q '\"meta\"' '$TMP_ROOT/skipd-dev/.aitools/config.json'"
run dev helpd --help
SKIP_FLAG=--skip-config
check "--help (dev): documents $SKIP_FLAG, no marker lines" \
    "[ \"\$(rc_of helpd-dev)\" = 0 ] && grep -q -- '$SKIP_FLAG' '$TMP_ROOT/helpd-dev.out' && ! grep -q -- '--- BEGIN' '$TMP_ROOT/helpd-dev.out' && ! grep -q -- '--- END' '$TMP_ROOT/helpd-dev.out'"

# ---------------------------------------------------------------------------
# Damaged payload: whole-file checksum, one damaged record, a malformed record,
# a missing payload and (.sh) a truncated script fail loudly
# ---------------------------------------------------------------------------
mkdir -p "$TMP_ROOT/bad/deploy"
cp -Rp "$TMP_ROOT/b1/deploy/." "$TMP_ROOT/bad/deploy/"
# corrupt_record FILE -- replace the first base64 line of scratch.md's record
corrupt_record() {
    perl -i -ne 'if ($skip) { print "QUJD\n"; $skip = 0; next } $skip = 1 if /^aitools\/shared\/rules\/scratch\.md\t/; print' "$1"
}
restore_bad() {  # the b1 payload and generated deploy-harness.sh
    cp -p "$TMP_ROOT/b1/deploy/deploy-harness.payload" "$TMP_ROOT/bad/deploy/deploy-harness.payload"
    cp -p "$TMP_ROOT/b1/deploy/deploy-harness.$EXT" "$TMP_ROOT/bad/deploy/deploy-harness.$EXT"
}
corrupt_record "$TMP_ROOT/bad/deploy/deploy-harness.payload"
BUILD=bad
run mdm corrupt
check "damaged payload (checksum): exit 1, ERROR payload damaged, nothing deployed" \
    "[ \"\$(rc_of corrupt-mdm)\" = 1 ] && row corrupt-mdm 'ERROR|harness files|payload damaged|sha256 mismatch: damaged or from another build (nothing deployed)' && [ \"\$(grep -c '^ERROR|' '$TMP_ROOT/corrupt-mdm.summary')\" = 1 ] && grep -q 'sha256 mismatch' '$TMP_ROOT/corrupt-mdm.out' && [ ! -e '$TMP_ROOT/corrupt-mdm/.aitools/rules' ]"
# The same damage with the script's sha256 updated: the record check catches it.
# The stage directory goes under pstmp/ (TMPDIR).
set_payload_sha "$TMP_ROOT/bad/deploy"
mkdir -p "$TMP_ROOT/pstmp"
PS_TMPDIR="$TMP_ROOT/pstmp/" run mdm record
# One ERROR record per damaged file; no aggregate record (the count line is info).
check "damaged record: exit 1, one ERROR row for that file, that file not deployed, the others are" \
    "[ \"\$(rc_of record-mdm)\" = 1 ] && grep -q '^ERROR|harness files|embedded aitools/shared/rules/scratch.md is damaged or cannot be written|.' '$TMP_ROOT/record-mdm.summary' && [ \"\$(grep -c '^ERROR|' '$TMP_ROOT/record-mdm.summary')\" = 1 ] && ! grep -q 'embedded file(s) damaged' '$TMP_ROOT/record-mdm.summary' && grep -q 'shared/rules/scratch.md is damaged' '$TMP_ROOT/record-mdm.out' && [ ! -e '$TMP_ROOT/record-mdm/.aitools/rules/scratch.md' ] && [ -f '$TMP_ROOT/record-mdm/.aitools/rules/tool-ops.md' ]"
# Its missing file is the consequence of that error: logged at info, no WARN
# record (one cause, one red line: logging.md 8.3; fix-forward 5899-6-L2-P1)
check "damaged record: the missing file is logged at info, no 'tracked but missing' WARN record" \
    "! grep -q '^WARN|harness files|' '$TMP_ROOT/record-mdm.summary' && grep -q '\[info\] shared/rules: scratch.md not deployed -- its embedded record is damaged (the error above)' '$TMP_ROOT/record-mdm.out' && ! grep -q 'tracked but missing' '$TMP_ROOT/record-mdm.out'"
# (The .ps1 stage-directory case, removed in a finally block on exit 1, is in
# the .ps1 harness.)
# A CRLF copy of the payload (Windows checkout with autocrlf) still verifies
restore_bad
perl -pi -e 's/\n/\r\n/' "$TMP_ROOT/bad/deploy/deploy-harness.payload"
run mdm crlf
check "CRLF payload: verified and deployed (exit 0)" \
    "[ \"\$(rc_of crlf-mdm)\" = 0 ] && cmp -s '$P1' '$TMP_ROOT/crlf-mdm/.aitools/rules/scratch.md'"
rm -f "$TMP_ROOT/bad/deploy/deploy-harness.payload"
run mdm nopayload
check "missing payload: exit 1, ERROR payload missing, nothing deployed" \
    "[ \"\$(rc_of nopayload-mdm)\" = 1 ] && grep -q '^ERROR|harness files|payload missing|.*deploy-harness.payload not found; it ships in deploy/ with this script (nothing deployed)\$' '$TMP_ROOT/nopayload-mdm.summary' && [ ! -e '$TMP_ROOT/nopayload-mdm/.aitools/rules' ]"
restore_bad
# Truncated copies (review B1): the guard is the first command, so every cut
# after it -- inside the inlined library (a bash parse error otherwise, exit
# 2), at a top-level line in section 1 (exit 0 with nothing done otherwise),
# or in sections 3-7 -- exits 1 with the row and deploys nothing.
# trunc_case NAME PERL_EXPR -- cut a copy of b1's script at byte PERL_EXPR($s = size, $t = text)
trunc_case() {
    cp -p "$TMP_ROOT/b1/deploy/deploy-harness.sh" "$TMP_ROOT/bad/deploy/deploy-harness.sh"
    perl -e 'my ($f, $e) = @ARGV; my $s = -s $f; open my $h, "<", $f or die; my $t = do { local $/; <$h> }; close $h; my $n = eval $e; die "no cut point\n" unless $n && $n < $s; truncate($f, $n) or die "truncate: $!\n"' \
        "$TMP_ROOT/bad/deploy/deploy-harness.sh" "$2"
    run mdm "$1"
}
trunc_case trunc40 'int($s * 0.40)'
check "truncated script at 40% (inside the library): exit 1, ERROR row, nothing deployed" \
    "[ \"\$(rc_of trunc40-mdm)\" = 1 ] && row trunc40-mdm 'ERROR|harness files|script truncated|end marker missing' && [ ! -e '$TMP_ROOT/trunc40-mdm/.aitools/rules' ]"
trunc_case truncs1 'index($t, "\n# 1. config.json") + 1'
check "truncated script at the section 1 heading: exit 1, ERROR row, nothing deployed" \
    "[ \"\$(rc_of truncs1-mdm)\" = 1 ] && row truncs1-mdm 'ERROR|harness files|script truncated|end marker missing' && [ ! -e '$TMP_ROOT/truncs1-mdm/.aitools/rules' ]"
trunc_case trunc95 'int($s * 0.95)'
check "truncated script at 95% (sections 3-7): exit 1, ERROR row, nothing deployed" \
    "[ \"\$(rc_of trunc95-mdm)\" = 1 ] && row trunc95-mdm 'ERROR|harness files|script truncated|end marker missing' && [ ! -e '$TMP_ROOT/trunc95-mdm/.aitools/rules' ]"
restore_bad
check "truncation guard: the first command of the generated .sh (before the library)" \
    "[ \"\$(perl -ne 'if (/^if command -v perl .*END OF GENERATED SCRIPT/) { print \$.; exit }' '$G/deploy-harness.sh')\" -lt \"\$(perl -ne 'if (/^logging_init\\b/ || /^set -euo pipefail\$/) { print \$.; exit }' '$G/deploy-harness.sh')\" ]"
# A record line with a non-numeric size (sha updated): malformed, payload damaged
perl -i -pe 's/^(aitools\/shared\/rules\/scratch\.md\t0\t)\d+/${1}x/' "$TMP_ROOT/bad/deploy/deploy-harness.payload"
set_payload_sha "$TMP_ROOT/bad/deploy"
run mdm malformed
check "malformed record (size not a number): exit 1, ERROR payload damaged, nothing deployed" \
    "[ \"\$(rc_of malformed-mdm)\" = 1 ] && grep -q '^ERROR|harness files|payload damaged|malformed record line: aitools/shared/rules/scratch.md' '$TMP_ROOT/malformed-mdm.summary' && [ \"\$(grep -c '^ERROR|' '$TMP_ROOT/malformed-mdm.summary')\" = 1 ] && grep -q 'malformed record' '$TMP_ROOT/malformed-mdm.out' && [ ! -e '$TMP_ROOT/malformed-mdm/.aitools/rules' ]"
BUILD=b1

# ---------------------------------------------------------------------------
# A dotprofile rule named like a shared rule (case differs): the dotprofile is
# not a harness source, so no conflict and nothing deployed from it
# ---------------------------------------------------------------------------
printf 'dotprofile copy\n' > "$DOT/claude/rules/Scratch.md"
gitc -C "$DOT" add -A
gitc -C "$DOT" commit -q -m dup
BUILD=b2
build b2
run dev dup
run mdm dup
check "dotprofile rule named like a shared rule: both exit 0, no ERROR row, same rows" \
    "[ \"\$(rc_of dup-dev)\" = 0 ] && same_rc dup && ! grep -q '^ERROR|' '$TMP_ROOT/dup-mdm.summary' && same_summary dup"
check "dotprofile rule named like a shared rule: shared copy deployed in MDM, same trees" \
    "cmp -s '$P1' '$TMP_ROOT/dup-mdm/.aitools/rules/scratch.md' && ! ls '$TMP_ROOT/dup-mdm/.aitools/rules' | grep -x 'Scratch.md' >/dev/null && same_trees dup"

# ---------------------------------------------------------------------------
# Build from a non-git dotprofile (pre-push step 7 builds into a git-archive copy)
# ---------------------------------------------------------------------------
mv "$DOT/.git" "$TMP_ROOT/dot.git"
BUILD=b3
build b3
mv "$TMP_ROOT/dot.git" "$DOT/.git"
# The dotprofile holds no harness source (shared/ only since 2026-11-06), so the
# snapshot never lists it and its git state cannot change the payload.
check "non-git dotprofile: build exit 0, no dotprofile directory snapshotted" \
    "[ \"\$(rc_of build-b3)\" = 0 ] && ! grep -q 'not in a git work tree -- embedding every file on disk' '$TMP_ROOT/build-b3.out'"
check "non-git dotprofile: generated deploy-harness identical to the git build" \
    "cmp -s '$TMP_ROOT/b2/deploy/deploy-harness.sh' '$TMP_ROOT/b3/deploy/deploy-harness.sh' && cmp -s '$TMP_ROOT/b2/deploy/deploy-harness.ps1' '$TMP_ROOT/b3/deploy/deploy-harness.ps1' && cmp -s '$TMP_ROOT/b2/deploy/deploy-harness.payload' '$TMP_ROOT/b3/deploy/deploy-harness.payload'"

# ---------------------------------------------------------------------------
# Markers (HARNESS Q6): a missing or duplicated marker fails the build, and the
# dotprofile deploy/ is left as it was (the build is staged)
# ---------------------------------------------------------------------------
# A copy of the sources build-deploy reads (not a git checkout: the snapshot
# lists files on disk, as for pre-push step 7's copy).
RC="$TMP_ROOT/repo-copy"
mkdir -p "$RC/.claude"
cp -Rp "$ROOT/scripts" "$ROOT/shared" "$ROOT/reference" "$ROOT/registries" "$RC/"
if [ -d "$ROOT/.claude/hooks" ]; then cp -Rp "$ROOT/.claude/hooks" "$RC/.claude/"; fi
cp -p "$DOT/deploy/deploy-harness.sh" "$TMP_ROOT/deploy-before.sh"
# marker_build NAME PERL_EDIT FILE -- edit FILE in the copy, build, restore it
marker_build() {
    local hb="$TMP_ROOT/home-build-$1"
    cp -p "$RC/scripts/$3" "$TMP_ROOT/$3.orig"
    perl -i -pe "$2" "$RC/scripts/$3"
    write_config "$hb"
    OUT="$TMP_ROOT/build-$1.out"
    HOME="$hb" AITOOLS_USER_REPO_PATH="$DOT" \
        "$TB" "$RC/scripts/build-deploy.sh" > "$OUT" 2>&1
    echo $? > "$TMP_ROOT/build-$1.rc"
    cp -p "$TMP_ROOT/$3.orig" "$RC/scripts/$3"
}
marker_build nomark 's/^# --- END source setup .*\n//' deploy-harness.sh
check "markers: a missing END marker fails the build (.sh source)" \
    "[ \"\$(rc_of build-nomark)\" != 0 ] && grep -q 'END source setup.*matches 0 lines' '$TMP_ROOT/build-nomark.out'"
marker_build dupmark 's/^(# --- BEGIN scope .*)$/$1\n$1/' deploy-harness.ps1
check "markers: a duplicated BEGIN marker fails the build (.ps1 source)" \
    "[ \"\$(rc_of build-dupmark)\" != 0 ] && grep -q 'BEGIN scope.*matches 2 lines' '$TMP_ROOT/build-dupmark.out'"
check "markers: failed builds left the dotprofile deploy/ as it was" \
    "cmp -s '$TMP_ROOT/deploy-before.sh' '$DOT/deploy/deploy-harness.sh' && [ -f '$DOT/deploy/deploy-harness.payload' ]"

printf '\n%d passed, %d failed, %d skipped (%s: %s scripts)\n' "$PASS" "$FAIL" "$SKIP" "$TEST_PLATFORM" "$LANG_RUN"
[ "$FAIL" -eq 0 ]
