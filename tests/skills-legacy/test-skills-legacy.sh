#!/usr/bin/env bash
# test-skills-legacy.sh -- tests for setup-user-skills.sh/.ps1 as the fallback
# skills deployer (FD-9, plans/skills-and-rules-fanout.md FO-6), dev path and the
# generated MDM copies that scripts/build-deploy.sh writes into <dotprofile>/deploy/
#
# Cases (the summary rows of the .sh and the .ps1 must be the same):
#   fallback     no ~/.aitools/skills: shared + dotprofile skills deployed to
#                ~/.claude/skills and ~/.cursor/skills ("claude skills" and
#                "cursor skills" rows), no "skills" row; reverse discovery finds
#                a user-created skill; old aitool-ops / aitool-eval copies
#                (retired by PR 129, in no manifest) are not offered (both
#                modes)
#   fanned-out   ~/.aitools/skills exists: nothing written, only the row
#                OK "skills" "n/a (fanned out)"; reverse discovery ignores
#                harness names (directory entries, manifest lines of every
#                source, compared case-insensitively) and backup names, and
#                still finds a user-created skill; dry run the same; an empty
#                ~/.aitools/skills is fanned out too
#   header-bad   a manifest with a bad header: directory names still ignored,
#                a manifest-only name is offered again
#   no dotprofile  fanned out, resolver finds none: no adoption offered, exit 0
#   resolver error fanned out and fallback: the resolver's ERROR "dotprofile"
#                record is the only ERROR (logging.md 8.3, one cause, one red
#                line: the consumer lines are logged at info), no fan-out rows,
#                nothing deployed or offered, exit 1
#   unreadable   fanned out, manifest, ~/.aitools/skills or ~/.claude/skills
#                unreadable (chmod 000): ERROR "skills" "no adopt: ..." record
#                with a reason (its text differs per twin: asserted inline, the
#                golden holds <reason>), the same log prefix in .sh and .ps1,
#                exit 1
#   pty adopt    fanned out, [a]dopt on a pty writes the dotprofile; a failed
#                adopt is one ERROR "skills" "adopt to <target> failed" record,
#                written by the library (adopt_managed_file --tool skills)
#   one writer   setup-user-claude, setup-user-skills, setup-user-cursor in dev
#                order into one summary: each skills tool row exactly once, in
#                both modes (stub rg / agent on PATH: no installer runs)
#   MDM          the generated setup-user-skills.sh/.ps1 deploy without
#                ~/.aitools/skills and write only the n/a row when it exists
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness runs the .sh scripts on macOS/Linux and refuses Windows; the
# .ps1 scripts (and the generated MDM .ps1) are tested on Windows by
# tests/skills-legacy/test-skills-legacy.ps1. No guard is bypassed: the real
# scripts (and the real generated MDM scripts) run. Parity: the summary rows of
# each dev case (sorted, the resolver's own dotprofile and ACTION rows left
# out) must equal tests/skills-legacy/golden/<case>.rows (tests/lib/
# platform-lib.sh golden_match), written from this run with
# AITOOLS_TEST_UPDATE_GOLDEN=1; the Windows .ps1 run must produce the same
# file. chmod 000 cases need POSIX permissions (SKIP for root).
# A missing perl, git, node or python3 skips its cases locally; under CI=true
# it is a failure.
#
# Safe to re-run: every case runs under its own temp HOME (never the real HOME
# or a real dotprofile), removed on exit. The scripts run from a fixture copy of
# the repo (scripts/ copied unchanged from this checkout, shared/skills a
# fixture), so the skills are known. The build runs build-deploy.sh with an
# isolated HOME whose config.json points at a fixture dotprofile (a git repo in
# the temp dir). The resolver error is a stub (AITOOLS_PROFILE_SH,
# the lib's lookup override).
# Platform: macOS, Linux. Exit 1 if any case fails.
#
# Usage: bash tests/skills-legacy/test-skills-legacy.sh [--bash-only] [--help]
#   --bash-only  accepted for compatibility (no-op): the harness always runs only .sh
#   AITOOLS_TEST_BASH=/bin/bash  the bash that runs the scripts under test

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment), so neither a uname shim
# on PATH nor an exported OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/skills-legacy/test-skills-legacy.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/skills-legacy/test-skills-legacy.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

for arg in "$@"; do
    case "$arg" in
        --help|-h) perl -ne 'last if $. > 1 && !/^#/; print if $. >= 2' "$0"; exit 0 ;;
        --bash-only) ;;
        *) printf 'Unknown option: %s (see --help)\n' "$arg"; exit 1 ;;
    esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/platform-lib.sh
. "$ROOT/tests/lib/platform-lib.sh"
TMP_ROOT="$(mktemp -d)"
# chmod first: undoes a chmod 000 case an interrupted run left behind
trap 'chmod -R u+rwx "$TMP_ROOT"; rm -rf "$TMP_ROOT"' EXIT
W="$TMP_ROOT/work"
mkdir -p "$W"
GOLDEN_DIR="$ROOT/tests/skills-legacy/golden"
GOLDEN_TMP="$TMP_ROOT"
L=sh                    # tag of the language under test in case names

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
            perl -pe 's/\e\[[0-9;]*m//g; s/^/      | /' "$OUT" | tail -n 25
        fi
    fi
}
skip() { printf 'SKIP %s\n' "$1"; SKIP=$((SKIP + 1)); }
# need_skip MSG: cases skipped because a tool is missing. Under CI (CI=true) that
# is a failure: a green CI run must not hide the parity, pty or MDM cases.
need_skip() {
    if [ "${CI:-}" = "true" ]; then
        printf 'FAIL %s (a required tool is missing under CI=true)\n' "$1"; FAIL=$((FAIL + 1))
    else
        skip "$1"
    fi
}

for t in perl git; do
    if ! command -v "$t" >/dev/null 2>&1; then
        if [ "${CI:-}" = "true" ]; then
            printf 'FAIL all cases (%s not found; required under CI=true)\n' "$t"
            exit 1
        fi
        printf 'SKIP all cases (%s not found)\n' "$t"
        exit 0
    fi
done
HAVE_NODE=false
if command -v node >/dev/null 2>&1; then HAVE_NODE=true; fi
PTY="$ROOT/tests/managed-files/pty-run.py"
HAVE_PTY=false
NO_PTY_WHY="python3 pty not available"
if command -v python3 >/dev/null 2>&1 && [ -f "$PTY" ]; then HAVE_PTY=true; fi
CAN_CHMOD_READ=true   # chmod 000 blocks reads (not for root)
if [ "$(id -u)" = 0 ]; then CAN_CHMOD_READ=false; fi

# The bash that runs the scripts under test (CI also runs macOS /bin/bash 3.2)
TB="${AITOOLS_TEST_BASH:-bash}"

gitc() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

skill() {  # skill DIR NAME TEXT -- DIR/NAME/SKILL.md holding TEXT
    mkdir -p "$1/$2"
    printf -- '---\nname: %s\n---\n%s\n' "$2" "$3" > "$1/$2/SKILL.md"
}

# --- Fixture dotprofile (a git repo in the temp dir) ---
DP="$TMP_ROOT/aitools-tess"
mkdir -p "$DP/claude/rules"
printf '# Prefs for {{PROFILE_NAME}}\n\n## Code Style\n\n- keep it simple\n' > "$DP/claude/CLAUDE.md"
printf 'rule one\n' > "$DP/claude/rules/r1.md"
printf '{"version":2,"identity":{"git":{"name":"Tess","email":"t@example.com"}},"profiles":{"m1":{"name":"Tess","company":""}}}\n' > "$DP/profile.json"
skill "$DP/claude/skills" dpskill "dotprofile skill"
git -C "$DP" init -q
gitc -C "$DP" add -A
gitc -C "$DP" commit -q -m fixture

# --- Fixture repo: this checkout's scripts/, a known shared/skills ---
FR="$TMP_ROOT/repo"
mkdir -p "$FR/shared/skills"
cp -R "$ROOT/scripts" "$FR/scripts"
skill "$FR/shared/skills" alpha "shared alpha"
skill "$FR/shared/skills" beta "shared beta"

# Resolver error stub: resolve_user_repo_path returns 3
printf '#!/usr/bin/env bash\nprintf "via\\tnone\\nerror\\tstub resolver failure\\n"\nexit 2\n' > "$W/fail.sh"

write_config() {  # write_config HOME_DIR [nodp | DOTPROFILE_DIR]
    mkdir -p "$1/.aitools"
    if [ "${2:-}" = nodp ]; then
        printf '{"machineAlias":"m1"}\n' > "$1/.aitools/config.json"
    else
        printf '{"userRepoPath":"%s","machineAlias":"m1"}\n' "${2:-$DP}" > "$1/.aitools/config.json"
    fi
}
# own_dotprofile CASE: a copy of the fixture dotprofile for CASE (adopt writes it)
own_dotprofile() {
    cp -R "$DP" "$TMP_ROOT/dp-$1"
    write_config "$TMP_ROOT/$1" "$TMP_ROOT/dp-$1"
}

# seed_harness HOME_DIR: ~/.aitools/skills as deploy-harness leaves it, plus a
# ~/.claude/skills holding harness skills, a backup, a retired name and one
# user-created skill ("mine")
seed_harness() {
    local h="$1" hs="$1/.aitools/skills" cs="$1/.claude/skills"
    mkdir -p "$hs"
    skill "$hs" alpha "harness alpha"
    skill "$hs" aitskill "aitools project skill"
    skill "$hs" CaseSkill "case"
    skill "$hs" "old.bak.20261001T000000Z" "harness backup"
    printf '# aitools skills manifest v1\naitskill\taitools\nalpha\tshared\nCaseSkill\tshared\ngone\tretired\n' > "$hs/.aitools-skills-manifest"
    skill "$cs" alpha "user alpha"
    skill "$cs" aitskill "fanned out"
    skill "$cs" caseskill "fanned out, other case"
    skill "$cs" gone "retired, kept by the fan-out"
    skill "$cs" "gone.bak.20261020T000000Z" "fan-out backup"
    skill "$cs" mine "user-created"
    retired_copies "$cs"
}
# retired_copies DIR: old aitools copies of retired skills (aitool-ops,
# aitool-eval, aitool-continue, tool-adopt): never offered for adoption
retired_copies() {
    skill "$1" aitool-ops "old aitools copy"
    skill "$1" Aitool-Eval "old aitools copy, other case"
    skill "$1" aitool-continue "retired skill copy"
    skill "$1" Tool-Adopt "retired skill copy, other case"
}
# retired_not_offered CASE: none of the retired copies offered, the log says why
# (same text in .sh and .ps1)
retired_not_offered() {
    ! found_any_of "$1" aitool-ops Aitool-Eval aitool-continue Tool-Adopt \
        && ! grep -qE 'Would offer to adopt ([Aa]itool-|[Tt]ool-)' "$TMP_ROOT/$1.out" \
        && found_log "$1" 'Not offered for adoption: aitool-ops (an aitools skill retired before the skills manifest existed; delete ~/.claude/skills/aitool-ops if you no longer use it)' \
        && found_log "$1" 'Not offered for adoption: Aitool-Eval (an aitools skill retired before the skills manifest existed; delete ~/.claude/skills/Aitool-Eval if you no longer use it)' \
        && found_log "$1" 'Not offered for adoption: aitool-continue (an aitools skill retired before the skills manifest existed; delete ~/.claude/skills/aitool-continue if you no longer use it)' \
        && found_log "$1" 'Not offered for adoption: Tool-Adopt (an aitools skill retired before the skills manifest existed; delete ~/.claude/skills/Tool-Adopt if you no longer use it)'
}

# run_env H SUMMARY [VAR=value...]: sets E, the env command of a run under HOME H
run_env() {
    local h="$1" s="$2"; shift 2
    E=(env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_USER_REPO_PATH -u AITOOLS_PROFILE_FILE
        -u AITOOLS_PROFILE_SH -u AITOOLS_PROFILE_PS1
        HOME="$h" AITOOLS_LOG_DIR="$h/logs" AITOOLS_SUMMARY_FILE="$s" "$@")
}
# script_cmd PATH_WITHOUT_EXT: sets X, the command running PATH.sh under $TB
script_cmd() {
    X=("$TB" "$1.sh")
}

# run_skills LANG CASE [stub] [args...] -- LANG sh (the language under test);
# HOME = $TMP_ROOT/CASE; stub = live|fail
run_skills() {
    local name="$2" stub="$3" h; shift 3
    h="$TMP_ROOT/$name"
    [ -f "$h/.aitools/config.json" ] || write_config "$h"
    OUT="$TMP_ROOT/$name.out"
    : > "$TMP_ROOT/$name.summary"
    if [ "$stub" = fail ]; then
        run_env "$h" "$TMP_ROOT/$name.summary" AITOOLS_PROFILE_SH="$W/fail.sh"
    else
        run_env "$h" "$TMP_ROOT/$name.summary"
    fi
    script_cmd "$FR/scripts/setup-user-skills"
    "${E[@]}" "${X[@]}" "$@" < /dev/null > "$OUT" 2>&1
    echo $? > "$TMP_ROOT/$name.rc"
}
# run_skills_pty LANG CASE INPUT -- as run_skills (live resolver), on a pty
# (tests/managed-files/pty-run.py) with INPUT typed at the prompts
run_skills_pty() {
    local name="$2" input="$3" h
    h="$TMP_ROOT/$name"
    [ -f "$h/.aitools/config.json" ] || write_config "$h"
    OUT="$TMP_ROOT/$name.out"
    : > "$TMP_ROOT/$name.summary"
    run_env "$h" "$TMP_ROOT/$name.summary"
    script_cmd "$FR/scripts/setup-user-skills"
    "${E[@]}" python3 "$PTY" --input "$input" --log "$OUT" -- "${X[@]}" > /dev/null 2>&1
    echo $? > "$TMP_ROOT/$name.rc"
}
rc_of() { cat "$TMP_ROOT/$1.rc"; }
row() { grep -qxF "$2" "$TMP_ROOT/$1.summary"; }
no_rows_for() { ! grep -q "^[A-Z]*|$2|" "$TMP_ROOT/$1.summary"; }
# skill rows: every row except the resolver's own (dotprofile, ACTION)
rows_of() { grep -v -e '^ACTION|' -e '|dotprofile|' "$TMP_ROOT/$1.summary" | LC_ALL=C sort; }
# golden_rows CASE: the skill rows of CASE ("<lang>-<name>") equal golden/<name>.rows,
# the same file for the .sh run (macOS/Linux) and the .ps1 run (Windows). The
# same rules as Golden-Rows in test-skills-legacy.ps1: the case's own dotprofile
# copy (dp-sh-<name>, dp-ps-<name>) as dp-<lang>-<name>; the reason of a failed
# adopt, an OS message (BSD and GNU mkdir, .NET word it differently; asserted
# per platform inline), as <OS error>; the non-empty reason of a "no adopt:"
# error (the .sh and .ps1 word it differently, the .ps1 with the .NET message;
# asserted per twin inline), as <reason>
golden_rows() {
    local name="${1#*-}"
    rows_of "$1" | perl -pe '
        s/\bdp-(?:sh|ps)-/dp-<lang>-/g;
        s{^(ERROR\|[^|]*\|adopt to [^|]* failed)\|.*$}{$1|<OS error>};
        s{^(ERROR\|[^|]*\|no adopt: [^|]*)\|.+$}{$1|<reason>};
    ' > "$TMP_ROOT/$1.rows"
    check "golden $L: $name: summary rows" "golden_match '$name.rows' '$TMP_ROOT/$1.rows'"
}
found() { grep -q "Found user-created skill: $2\$" "$TMP_ROOT/$1.out"; }
found_any_of() {  # found_any_of CASE NAME... -- 0 when any NAME was offered
    local c="$1" n; shift
    for n in "$@"; do if found "$c" "$n"; then return 0; fi; done
    return 1
}
same_text() { [ -f "$1" ] && [ "$(cat "$1")" = "$2" ]; }
FANOUT_ROW='OK|skills|n/a (fanned out)'
# found_log CASE TEXT: deploy.log of CASE holds TEXT (a fixed string)
found_log() { grep -qF -- "$2" "$TMP_ROOT/$1/logs/deploy.log"; }
# only_resolver_error CASE: the summary of CASE has exactly one ERROR record, the
# resolver's (ERROR|dotprofile|resolver failed|<stub's error text>)
only_resolver_error() {
    [ "$(grep -c '^ERROR|' "$TMP_ROOT/$1.summary")" = 1 ] \
        && grep -qxF 'ERROR|dotprofile|resolver failed|stub resolver failure' "$TMP_ROOT/$1.summary"
}
# error_count CASE: the number of ERROR records of CASE
error_count() { grep -c '^ERROR|' "$TMP_ROOT/$1.summary"; }

# ---------------------------------------------------------------------------
# Dev path
# ---------------------------------------------------------------------------
for lang in $L; do
    DRY="--dry-run"

    # fallback: no ~/.aitools/skills (shared/skills only; dotprofile claude/skills dead branch removed;
    # ~/.cursor/skills gated to Linux cursor-cloud only)
    c="$lang-fallback"
    skill "$TMP_ROOT/$c/.claude/skills" mine "user-created"
    retired_copies "$TMP_ROOT/$c/.claude/skills"
    run_skills "$lang" "$c" live
    check "$lang fallback: exit 0, claude skills 2 added, no cursor skills or skills row on local" \
        "[ \"\$(rc_of $c)\" = 0 ] && row $c 'OK|claude skills|2 added' && no_rows_for $c 'cursor skills' && no_rows_for $c skills"
    check "$lang fallback: shared skills deployed to ~/.claude/skills only (no dotprofile dpskill, no ~/.cursor/skills)" \
        "grep -q 'shared alpha' '$TMP_ROOT/$c/.claude/skills/alpha/SKILL.md' && [ -f '$TMP_ROOT/$c/.claude/skills/beta/SKILL.md' ] && [ ! -e '$TMP_ROOT/$c/.claude/skills/dpskill' ] && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ]"
    check "$lang fallback: reverse discovery finds the user-created skill" "found $c mine"
    check "$lang fallback: retired copies (aitool-ops/eval/continue, tool-adopt) not offered, kept, logged" \
        "retired_not_offered $c && [ -f '$TMP_ROOT/$c/.claude/skills/aitool-ops/SKILL.md' ] && [ -f '$TMP_ROOT/$c/.claude/skills/aitool-continue/SKILL.md' ] && [ -f '$TMP_ROOT/$c/.claude/skills/Tool-Adopt/SKILL.md' ]"
    golden_rows "$c"

    # fanned out: ~/.aitools/skills exists
    c="$lang-fan"
    seed_harness "$TMP_ROOT/$c"
    run_skills "$lang" "$c" live
    check "$lang fanned out: exit 0, only the skills n/a row (no claude skills / cursor skills rows)" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ]"
    check "$lang fanned out: nothing deployed (no ~/.cursor/skills, beta absent, alpha kept)" \
        "[ ! -e '$TMP_ROOT/$c/.cursor/skills' ] && [ ! -e '$TMP_ROOT/$c/.claude/skills/beta' ] && [ ! -e '$TMP_ROOT/$c/.claude/skills/dpskill' ] && grep -q 'user alpha' '$TMP_ROOT/$c/.claude/skills/alpha/SKILL.md'"
    check "$lang fanned out: log names the fan-out owners (same text in .sh and .ps1)" \
        "found_log $c 'Skills are fanned out from ~/.aitools/skills by setup-user-claude (claude skills), setup-user-agents (agents skills), and setup-user-cursor (cursor skills, cursor-cloud only): not deploying them here'"
    check "$lang fanned out: harness names (entry, manifest, other case) and backups not offered" \
        "! found_any_of $c alpha aitskill caseskill gone gone.bak.20261020T000000Z"
    check "$lang fanned out: reverse discovery still finds the user-created skill" "found $c mine"
    check "$lang fanned out: retired copies (aitool-ops/eval/continue, tool-adopt) not offered, kept, logged" \
        "retired_not_offered $c && [ -f '$TMP_ROOT/$c/.claude/skills/Aitool-Eval/SKILL.md' ] && [ -f '$TMP_ROOT/$c/.claude/skills/aitool-continue/SKILL.md' ]"
    golden_rows "$c"

    c="$lang-fandry"
    seed_harness "$TMP_ROOT/$c"
    run_skills "$lang" "$c" live "$DRY"
    check "$lang fanned out, dry run: n/a row only, nothing written, adoption only previewed" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ] && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ] && grep -q 'Would offer to adopt mine' '$OUT' && ! grep -q 'Would offer to adopt alpha' '$OUT' && ! grep -qE 'Would offer to adopt ([Aa]itool-|[Tt]ool-)' '$OUT'"

    # header-bad manifest: directory names still count, manifest-only names do not
    c="$lang-hbad"
    seed_harness "$TMP_ROOT/$c"
    printf '# not a manifest\naitskill\taitools\ngone\tretired\n' > "$TMP_ROOT/$c/.aitools/skills/.aitools-skills-manifest"
    run_skills "$lang" "$c" live
    check "$lang header-bad manifest: exit 0, directory names ignored, manifest-only 'gone' offered" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ] && ! found_any_of $c alpha aitskill && found $c gone && grep -q 'Skills manifest header not recognised' '$OUT'"
    golden_rows "$c"

    # no dotprofile: nothing can be adopted
    c="$lang-nodp"
    write_config "$TMP_ROOT/$c" nodp
    seed_harness "$TMP_ROOT/$c"
    run_skills "$lang" "$c" live
    check "$lang fanned out, no dotprofile: exit 0, n/a row only, no adoption offered" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ] && ! found $c mine"
    golden_rows "$c"

    # resolver error: the resolver's ERROR "dotprofile" record is the only one;
    # the consumer's consequence is logged at info (logging.md 8.3, one cause,
    # one red line)
    c="$lang-rerr"
    seed_harness "$TMP_ROOT/$c"
    run_skills "$lang" "$c" fail
    check "$lang fanned out, resolver error: exit 1, n/a row + the resolver's ERROR only, no fan-out rows, nothing offered" \
        "[ \"\$(rc_of $c)\" = 1 ] && row $c '$FANOUT_ROW' && only_resolver_error $c && no_rows_for $c 'claude skills' && no_rows_for $c 'cursor skills' && ! found $c mine && found_log $c '[info] Dotprofile unresolved (resolver error above) -- reverse discovery not run, so no skill can be adopted to the dotprofile'"
    golden_rows "$c"
    c="$lang-rerrfb"
    run_skills "$lang" "$c" fail
    check "$lang fallback, resolver error: exit 1, the resolver's ERROR only, nothing deployed" \
        "[ \"\$(rc_of $c)\" = 1 ] && only_resolver_error $c && no_rows_for $c 'claude skills' && no_rows_for $c 'cursor skills' && no_rows_for $c skills && [ ! -e '$TMP_ROOT/$c/.claude/skills' ] && found_log $c '[info] Dotprofile unresolved (resolver error above) -- skills not deployed, so shared copies cannot replace dotprofile versions'"
    golden_rows "$c"

    # unreadable manifest / harness directory
    if $CAN_CHMOD_READ; then
        c="$lang-mfu"
        seed_harness "$TMP_ROOT/$c"
        chmod 000 "$TMP_ROOT/$c/.aitools/skills/.aitools-skills-manifest"
        run_skills "$lang" "$c" live
        chmod 644 "$TMP_ROOT/$c/.aitools/skills/.aitools-skills-manifest"
        check "$lang unreadable manifest: exit 1, one ERROR skills record, reverse discovery not run" \
            "[ \"\$(rc_of $c)\" = 1 ] && row $c '$FANOUT_ROW' && [ \"\$(error_count $c)\" = 1 ] && grep -q '^ERROR|skills|no adopt: manifest unreadable|.' '$TMP_ROOT/$c.summary' && ! found $c mine && found_log $c '[error] no adopt: manifest unreadable: '"
        # The .sh reason: read_harness_manifest's own line (perl's \$! for EACCES)
        check "$lang unreadable manifest: reason names the manifest and the OS error" \
            "row $c 'ERROR|skills|no adopt: manifest unreadable|cannot read $TMP_ROOT/$c/.aitools/skills/.aitools-skills-manifest: Permission denied'"
        golden_rows "$c"
        c="$lang-hdu"
        seed_harness "$TMP_ROOT/$c"
        chmod 000 "$TMP_ROOT/$c/.aitools/skills"
        run_skills "$lang" "$c" live
        chmod 755 "$TMP_ROOT/$c/.aitools/skills"
        check "$lang unreadable ~/.aitools/skills: exit 1, one ERROR skills record, reverse discovery not run" \
            "[ \"\$(rc_of $c)\" = 1 ] && row $c '$FANOUT_ROW' && [ \"\$(error_count $c)\" = 1 ] && grep -q '^ERROR|skills|no adopt: harness unreadable|.' '$TMP_ROOT/$c.summary' && ! found $c mine && found_log $c '[error] no adopt: harness unreadable: '"
        check "$lang unreadable ~/.aitools/skills: the .sh reason" \
            "row $c 'ERROR|skills|no adopt: harness unreadable|~/.aitools/skills is not readable -- reverse discovery not run'"
        golden_rows "$c"
        # Audit B N1: an unreadable ~/.claude/skills is an error, not an empty scan
        c="$lang-dstu"
        seed_harness "$TMP_ROOT/$c"
        chmod 000 "$TMP_ROOT/$c/.claude/skills"
        run_skills "$lang" "$c" live
        chmod 755 "$TMP_ROOT/$c/.claude/skills"
        check "$lang unreadable ~/.claude/skills: exit 1, one ERROR skills 'no adopt: target unreadable', logged" \
            "[ \"\$(rc_of $c)\" = 1 ] && row $c '$FANOUT_ROW' && [ \"\$(error_count $c)\" = 1 ] && grep -q '^ERROR|skills|no adopt: target unreadable|.' '$TMP_ROOT/$c.summary' && no_rows_for $c 'claude skills' && ! found $c mine && found_log $c '[error] no adopt: target unreadable: '"
        check "$lang unreadable ~/.claude/skills: the .sh reason" \
            "row $c 'ERROR|skills|no adopt: target unreadable|~/.claude/skills is not readable -- reverse discovery not run'"
        golden_rows "$c"
    else
        skip "$lang unreadable cases (chmod does not block reads here)"
    fi

    # empty harness: still fanned out (the fan-out gates on the directory too)
    c="$lang-empty"
    mkdir -p "$TMP_ROOT/$c/.aitools/skills"
    skill "$TMP_ROOT/$c/.claude/skills" mine "user-created"
    run_skills "$lang" "$c" live
    check "$lang empty ~/.aitools/skills: n/a row only, nothing deployed, user skill still found" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ] && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ] && [ ! -e '$TMP_ROOT/$c/.claude/skills/alpha' ] && found $c mine"
    golden_rows "$c"

    # pty: adopt in fan-out mode writes the dotprofile; a failed adopt is one
    # "skills" record (review N1), never "claude skills"
    if $HAVE_PTY; then
        c="$lang-adopt"
        own_dotprofile "$c"
        seed_harness "$TMP_ROOT/$c"
        run_skills_pty "$lang" "$c" 'a\n'
        check "$lang pty adopt (fanned out): exit 0, mine adopted to the dotprofile, n/a row only" \
            "[ \"\$(rc_of $c)\" = 0 ] && grep -q 'user-created' '$TMP_ROOT/dp-$c/claude/skills/mine/SKILL.md' && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ]"
        golden_rows "$c"
        if $CAN_CHMOD_READ; then
            c="$lang-adoptfail"
            own_dotprofile "$c"
            seed_harness "$TMP_ROOT/$c"
            chmod 555 "$TMP_ROOT/dp-$c/claude/skills"
            run_skills_pty "$lang" "$c" 'a\n'
            chmod 755 "$TMP_ROOT/dp-$c/claude/skills"
            # The library records the failed write at the source, once, under the
            # tool setup-user-skills passes (logging.md 8.3; adopt_managed_file
            # --tool skills: WHAT the target, REASON mkdir's output); the script
            # adds no "adopt failed" record of its own
            AF_WHAT="adopt to $TMP_ROOT/dp-$c/claude/skills/mine/SKILL.md failed"
            check "$lang pty adopt failure (fanned out): exit 1, one ERROR record (skills), no claude skills row" \
                "[ \"\$(rc_of $c)\" = 1 ] && [ \"\$(error_count $c)\" = 1 ] && ! grep -q '|adopt failed: mine' '$TMP_ROOT/$c.summary' && no_rows_for $c 'claude skills' && [ ! -e '$TMP_ROOT/dp-$c/claude/skills/mine' ]"
            check "$lang pty adopt failure: the library's ERROR skills record for the write, with its reason" \
                "[ \"\$(grep -cF 'ERROR|skills|$AF_WHAT|' '$TMP_ROOT/$c.summary')\" = 1 ]"
            if [ "$TEST_PLATFORM" = macos ]; then
                check "$lang pty adopt failure: reason is BSD mkdir's message" \
                    "row $c 'ERROR|skills|$AF_WHAT|cannot create its directory: mkdir: $TMP_ROOT/dp-$c/claude/skills/mine: Permission denied'"
            else
                check "$lang pty adopt failure: reason is mkdir's message (Permission denied)" \
                    "grep -F 'ERROR|skills|$AF_WHAT|cannot create its directory: mkdir: ' '$TMP_ROOT/$c.summary' | grep -E 'Permission denied\$' >/dev/null"
            fi
            golden_rows "$c"
        else
            skip "$lang pty adopt failure (chmod does not block writes here)"
        fi
    else
        need_skip "$lang pty adopt cases ($NO_PTY_WHY)"
    fi
done

# ---------------------------------------------------------------------------
# One writer per row (review N2): a dev-order run (setup-user-claude, then
# setup-user-skills, then setup-user-cursor) into one summary file writes each
# skills tool row exactly once -- fallback: "claude skills" and "cursor skills"
# from setup-user-skills; fanned out: both from the fan-out plus "skills" n/a
# ---------------------------------------------------------------------------
# Stub rg and agent first on PATH: setup-user-cursor finds them installed, so no
# installer runs (as tests/rules-fanout-cursor does).
SB="$W/stub-bin"
mkdir -p "$SB"
printf '#!/usr/bin/env bash\necho "ripgrep 14.1.0"\n' > "$SB/rg"
printf '#!/usr/bin/env bash\necho "2026.05.21-stub"\n' > "$SB/agent"
chmod +x "$SB/rg" "$SB/agent"
# run_dev_order LANG CASE -- the three scripts (the real ones, guards on), one
# HOME, one summary file
run_dev_order() {
    local name="$2" h s rc=0
    h="$TMP_ROOT/$name"
    [ -f "$h/.aitools/config.json" ] || write_config "$h"
    OUT="$TMP_ROOT/$name.out"
    : > "$TMP_ROOT/$name.summary"; : > "$OUT"
    run_env "$h" "$TMP_ROOT/$name.summary" PATH="$SB:$PATH"
    for s in setup-user-claude setup-user-agents setup-user-cursor setup-user-skills; do
        script_cmd "$FR/scripts/$s"
        "${E[@]}" "${X[@]}" < /dev/null >> "$OUT" 2>&1 || rc=1
    done
    echo "$rc" > "$TMP_ROOT/$name.rc"
    OUT="$TMP_ROOT/$name.summary"   # a failed check shows the rows
}
# count_rows CASE TOOL: the status rows (OK / WARN / ERROR, not DETAIL) for TOOL
count_rows() { grep -cE "^(OK|WARN|ERROR)\|$2\|" "$TMP_ROOT/$1.summary"; }
for lang in $L; do
    c="$lang-order-fb"
    mkdir -p "$TMP_ROOT/$c/.cursor"
    run_dev_order "$lang" "$c"
    check "$lang dev order, fallback: claude skills, agents skills, and cursor skills rows once each, no skills row" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(count_rows $c 'claude skills')\" = 1 ] && [ \"\$(count_rows $c 'agents skills')\" = 1 ] && [ \"\$(count_rows $c 'cursor skills')\" = 1 ] && [ \"\$(count_rows $c skills)\" = 0 ] && row $c 'OK|claude skills|2 added' && row $c 'OK|agents skills|n/a (no harness skills)' && row $c 'OK|cursor skills|n/a (uses ~/.agents/skills)' && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ]"
    c="$lang-order-fan"
    mkdir -p "$TMP_ROOT/$c/.cursor" "$TMP_ROOT/$c/.aitools/skills"
    skill "$TMP_ROOT/$c/.aitools/skills" alpha "harness alpha"
    printf '# aitools skills manifest v1\nalpha\tshared\n' > "$TMP_ROOT/$c/.aitools/skills/.aitools-skills-manifest"
    run_dev_order "$lang" "$c"
    check "$lang dev order, fanned out: claude skills, agents skills, cursor skills and skills rows once each" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(count_rows $c 'claude skills')\" = 1 ] && [ \"\$(count_rows $c 'agents skills')\" = 1 ] && [ \"\$(count_rows $c 'cursor skills')\" = 1 ] && [ \"\$(count_rows $c skills)\" = 1 ] && row $c '$FANOUT_ROW' && row $c 'OK|cursor skills|n/a (uses ~/.agents/skills)' && grep -q 'harness alpha' '$TMP_ROOT/$c/.claude/skills/alpha/SKILL.md' && grep -q 'harness alpha' '$TMP_ROOT/$c/.agents/skills/alpha/SKILL.md' && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ]"
done

# ---------------------------------------------------------------------------
# MDM: the generated setup-user-skills.sh (the build also writes the .ps1, which
# the Windows harness parses and runs)
# ---------------------------------------------------------------------------
if ! $HAVE_NODE; then
    need_skip "MDM cases (node not found; build-deploy needs it)"
    printf '\n%d passed, %d failed, %d skipped (%s: sh scripts)\n' "$PASS" "$FAIL" "$SKIP" "$TEST_PLATFORM"
    [ "$FAIL" -eq 0 ]
    exit
fi

HB="$TMP_ROOT/home-build"
write_config "$HB"
OUT="$TMP_ROOT/build.out"
env -u AITOOLS_USER_REPO_PATH -u AITOOLS_SUMMARY_FILE -u AITOOLS_PROFILE_SH -u AITOOLS_PROFILE_PS1 \
    HOME="$HB" AITOOLS_LOG_DIR="$HB/logs" "$TB" "$ROOT/scripts/build-deploy.sh" > "$OUT" 2>&1
BUILD_RC=$?
G="$DP/deploy"
check "build: exit 0, setup-user-skills.sh/.ps1 generated, bash -n ($TB)" \
    "[ '$BUILD_RC' = 0 ] && [ -x '$G/setup-user-skills.sh' ] && [ -f '$G/setup-user-skills.ps1' ] && '$TB' -n '$G/setup-user-skills.sh'"
check "build: the generated scripts carry the harness check and gate the embedded deploy" \
    "grep -qF 'SKILLS_HARNESS_DIR=\"\$HOME/.aitools/skills\"' '$G/setup-user-skills.sh' && grep -qF 'if [ \"\$SKILLS_FANNED_OUT\" != \"true\" ]; then' '$G/setup-user-skills.sh' && grep -qF '\$skillsHarnessDir = ' '$G/setup-user-skills.ps1' && grep -qF 'if (-not \$skillsFannedOut) {' '$G/setup-user-skills.ps1'"

# One shared skill the build embedded (the real shared/skills of this checkout)
SHARED_ONE=""
for d in "$ROOT/shared/skills"/*/; do
    if [ -f "$d/SKILL.md" ]; then SHARED_ONE=$(basename "$d"); break; fi
done

run_mdm() {  # run_mdm LANG CASE -- the generated script (as built, guard on); HOME = $TMP_ROOT/CASE
    local name="$2" h
    h="$TMP_ROOT/$name"; mkdir -p "$h"
    OUT="$TMP_ROOT/$name.out"; : > "$TMP_ROOT/$name.summary"
    run_env "$h" "$TMP_ROOT/$name.summary"
    script_cmd "$G/setup-user-skills"
    "${E[@]}" "${X[@]}" < /dev/null > "$OUT" 2>&1
    echo $? > "$TMP_ROOT/$name.rc"
}

for lang in $L; do
    c="mdm-$lang-fb"
    run_mdm "$lang" "$c"
    check "MDM $lang without ~/.aitools/skills: exit 0, embedded skills deployed to ~/.claude/skills only on local ($SHARED_ONE)" \
        "[ \"\$(rc_of $c)\" = 0 ] && grep -q '^OK|claude skills|' '$TMP_ROOT/$c.summary' && no_rows_for $c 'cursor skills' && no_rows_for $c skills && [ -f '$TMP_ROOT/$c/.claude/skills/$SHARED_ONE/SKILL.md' ] && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ]"
    c="mdm-$lang-fan"
    mkdir -p "$TMP_ROOT/$c/.aitools/skills"
    run_mdm "$lang" "$c"
    check "MDM $lang with ~/.aitools/skills: exit 0, only the skills n/a row, nothing deployed" \
        "[ \"\$(rc_of $c)\" = 0 ] && [ \"\$(rows_of $c)\" = '$FANOUT_ROW' ] && [ ! -e '$TMP_ROOT/$c/.claude/skills' ] && [ ! -e '$TMP_ROOT/$c/.cursor/skills' ]"
done

printf '\n%d passed, %d failed, %d skipped (%s: sh scripts)\n' "$PASS" "$FAIL" "$SKIP" "$TEST_PLATFORM"
[ "$FAIL" -eq 0 ]
