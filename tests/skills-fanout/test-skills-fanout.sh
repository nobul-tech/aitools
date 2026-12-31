#!/usr/bin/env bash
# test-skills-fanout.sh -- tests for the skills fan-out (lib fanout_harness_skills /
# Invoke-HarnessSkillsFanout) as scripts/setup-user-claude.sh and .ps1 run it:
# ~/.aitools/skills -> ~/.claude/skills. Every skill directory is fanned out except
# the ones the skills manifest retires; every file under it (nested too), *.bak.*
# names and hidden entries skipped; the executable bit follows the harness copy; a
# directory or symlink in ~/.claude/skills the fan-out did not deploy (the firecrawl
# symlinks, a third-party skill) is preserved; the copy of a retired skill removed
# only when it holds the harness copy's files, after a backup beside ~/.claude/skills;
# adopt target from the manifest source. One case fills ~/.aitools/skills with the
# real deploy-harness (FO-2 manifest) from this checkout. Cursor cases (FO-5):
# setup-user-cursor step 5 fans out to ~/.cursor/skills with no adopt target
# (retired prune, user skill and symlink kept; the whole script runs, stub
# rg/agent on PATH).
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness runs setup-user-claude.sh, setup-user-cursor.sh and
# deploy-harness.sh on macOS/Linux and refuses Windows; the .ps1 scripts are
# tested on Windows by tests/skills-fanout/test-skills-fanout.ps1. No guard is
# bypassed: the real scripts run.
# Parity between the halves: each parity point writes one record (exit code;
# the skills tree as "path md5 [x]", relative, LC_ALL=C sorted, a backup file
# once as "path.bak.TS (backup)", symlinks left out -- they are checked
# explicitly; the ACTION and skills summary rows, sorted; HOME as "HOME" with
# slashes after it, the temp root as <TMP>, the run's backup directory as
# skills.bak.<UTC>, an error reason that is an OS message (mkdir, rm; BSD, GNU
# and .NET word them differently) as <OS error>, asserted per platform inline)
# that must equal tests/skills-fanout/golden/<case>.txt,
# which the Windows harness checks too (tests/lib/platform-lib.sh
# golden_match). AITOOLS_TEST_UPDATE_GOLDEN=1 on macOS/Linux rewrites the files
# from the .sh run. Cases a platform cannot build (chmod 000 reads as root;
# case-only duplicates on a case-insensitive file system) are SKIP there, with
# the reason. The real-harness case has no golden file (its tree is this
# checkout's own skills): its explicit checks run on every platform.
#
# Safe to re-run: every case runs a copy of scripts/ in a temp aitools checkout,
# under its own temp HOME, with a temp git dotprofile (all removed on exit); the
# real HOME, ~/.aitools and dotprofile are never touched.
# Platform: macOS, Linux (perl, git; python3 for the pty cases). Exit 1 if any
# case fails. Spec: plans/skills-and-rules-fanout.md 3.4.
#
# Usage: bash tests/skills-fanout/test-skills-fanout.sh [--bash-only] [--help]
#   --bash-only  accepted for compatibility (no-op): the harness always runs only .sh
#   AITOOLS_TEST_BASH=/bin/bash runs the scripts under that bash (CI: macOS 3.2)

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment), so neither a uname shim
# on PATH nor an exported OSTYPE hides Git Bash.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/skills-fanout/test-skills-fanout.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/skills-fanout/test-skills-fanout.ps1 with pwsh.\n' >&2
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
PTY="$ROOT/tests/managed-files/pty-run.py"
TMP_ROOT="$(mktemp -d)"
GOLDEN_DIR="$ROOT/tests/skills-fanout/golden"
GOLDEN_TMP="$TMP_ROOT"
L=sh                    # tag of the language under test: HOME $C/$L, output $C/$L.out
cleanup() {
    # chmod 000 cases: restore so rm can remove them
    chmod -R u+rwx "$TMP_ROOT" 2>/dev/null || printf 'warn: chmod restore failed under %s\n' "$TMP_ROOT"
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT
TB="${AITOOLS_TEST_BASH:-bash}"   # CI also runs macOS /bin/bash 3.2

PASS=0
FAIL=0
SKIP=0
C=""

check() {  # name, condition (eval'd)
    if eval "$2"; then
        printf 'PASS %s\n' "$1"; PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1))
        if [ -n "$C" ] && [ -f "$C/$L.out" ]; then
            perl -pe 's/\e\[[0-9;]*m//g; s/^/      | /' "$C/$L.out" | tail -n 25
        fi
    fi
}
skip() { printf 'SKIP %s\n' "$1"; SKIP=$((SKIP + 1)); }

for t in perl git; do
    if ! command -v "$t" >/dev/null 2>&1; then
        # In CI a missing tool is a broken runner, not a reason to pass
        if [ -n "${CI:-}" ]; then printf 'FAIL %s not found (CI=%s)\n' "$t" "$CI"; exit 1; fi
        printf 'SKIP all cases (%s not found)\n' "$t"
        exit 0
    fi
done
die() { printf 'FAIL fixture setup: %s\n' "$1"; exit 1; }
HAVE_PTY=false
NO_PTY_WHY="python3 not found"
if command -v python3 >/dev/null 2>&1 && [ -f "$PTY" ]; then HAVE_PTY=true; fi
CAN_CHMOD_READ=true   # chmod 000 blocks reads (not for root)
if [ "$(id -u)" = 0 ]; then CAN_CHMOD_READ=false; fi
CASE_SENSITIVE_FS=false
: > "$TMP_ROOT/cs-probe"
if [ ! -e "$TMP_ROOT/CS-PROBE" ]; then CASE_SENSITIVE_FS=true; fi

gitc() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

# --- Temp aitools checkout: a copy of scripts/ (adopt targets of shared and
# aitools skills land here, never in this repo) ---
A="$TMP_ROOT/aitools"
# A package payload (git archive) has the same files but no .git: adopt into it
# is never offered. The fan-out counts only a git checkout.
PAYLOAD="$TMP_ROOT/payload"
REPO="$A"   # the checkout run_one / run_pty run setup-user-claude from
# --- Fixture dotprofile (a git repo, no remote: an adopt commits, the push fails) ---
DP="$TMP_ROOT/aitools-tess"
# Every fixture step must succeed (a subshell with -e): a broken fixture fails the suite
( set -e
mkdir -p "$A/scripts" "$A/shared/skills/s1" "$A/shared/skills/dup" "$A/.claude/skills/p1" "$A/.claude/skills/dup"
# Plain copies (no script is patched; each runs with its OS guard on)
for f in setup-user-claude.sh setup-user-claude.ps1 aitools-lib.sh aitools-lib.ps1 aitools-profile.sh aitools-profile.ps1 aitools-json.pl aitools-json.ps1; do
    cp "$ROOT/scripts/$f" "$A/scripts/$f"
done
cp "$ROOT/shared/claude-shared.md" "$A/shared/claude-shared.md"
printf '## shared s1\n' > "$A/shared/skills/s1/SKILL.md"
printf '## project p1\n' > "$A/.claude/skills/p1/SKILL.md"
printf '## dup shared\n' > "$A/shared/skills/dup/SKILL.md"
printf '## dup project\n' > "$A/.claude/skills/dup/SKILL.md"
mkdir -p "$PAYLOAD"
cp -R "$A/scripts" "$A/shared" "$A/.claude" "$PAYLOAD/"
git -C "$A" init -q
mkdir -p "$DP/claude/skills/d1"
printf '# Prefs for {{PROFILE_NAME}}\n\n## Code Style\n\n- keep it simple\n' > "$DP/claude/CLAUDE.md"
printf '{"version":2,"identity":{"git":{"name":"Tess","email":"t@example.com"}},"profiles":{"m1":{"name":"Tess","company":""}}}\n' > "$DP/profile.json"
printf '## dot d1\n' > "$DP/claude/skills/d1/SKILL.md"
git -C "$DP" init -q
gitc -C "$DP" add -A
gitc -C "$DP" commit -q -m fixture
) || die "the temp aitools checkout or fixture dotprofile could not be created"

# --- Case helpers ---
# H: the HOME of the run being seeded (set by case_run for each language)
hskill() {  # hskill NAME REL TEXT: ~/.aitools/skills/NAME/REL
    mkdir -p "$(dirname "$H/.aitools/skills/$1/$2")"; printf '%s\n' "$3" > "$H/.aitools/skills/$1/$2"
}
dskill() {  # dskill NAME REL TEXT: ~/.claude/skills/NAME/REL (already deployed)
    mkdir -p "$(dirname "$H/.claude/skills/$1/$2")"; printf '%s\n' "$3" > "$H/.claude/skills/$1/$2"
}
# manifest <line>...: ~/.aitools/skills/.aitools-skills-manifest (v1); "|" stands for the TAB
manifest() {
    mkdir -p "$H/.aitools/skills"
    { printf '# aitools skills manifest v1\n'
      for l in "$@"; do printf '%s\n' "$l" | tr '|' '\t'; done
    } > "$H/.aitools/skills/.aitools-skills-manifest"
}

TMP_FORMS="$TMP_ROOT"   # the temp root as a log prints it (lognorm)

# run_env H SUMMARY [VAR=value...]: sets E, the env command of a run under HOME H
run_env() {
    local h="$1" s="$2"; shift 2
    E=(env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_USER_REPO_PATH -u AITOOLS_PROFILE_FILE
        -u AITOOLS_PROFILE_SH -u AITOOLS_PROFILE_PS1
        HOME="$h" USERPROFILE="$h" AITOOLS_LOG_DIR="$h/logs"
        AITOOLS_SUMMARY_FILE="$s" GIT_CONFIG_GLOBAL="$h/.gitconfig"
        GIT_CONFIG_NOSYSTEM=1 "$@")
}
# script_cmd DIR BASE: sets X, the command running DIR/BASE.sh under $TB
script_cmd() {
    X=("$TB" "$1/$2.sh")
}

# run_one [FLAG]: run setup-user-claude non-interactively under $C/$L
# (RUN_PATH_PRE, when set: a stub directory put first on PATH, fault injection)
RUN_PATH_PRE=""
run_one() {
    local flag="${1:-}"
    if [ -n "$RUN_PATH_PRE" ]; then
        run_env "$C/$L" "$C/$L.summary" PATH="$RUN_PATH_PRE:$PATH"
    else
        run_env "$C/$L" "$C/$L.summary"
    fi
    script_cmd "$REPO/scripts" setup-user-claude
    : > "$C/$L.summary"
    "${E[@]}" "${X[@]}" ${flag:+"$flag"} < /dev/null > "$C/$L.out" 2>&1
    echo $? > "$C/$L.rc"
}

# run_pty INPUT: the same on a pty (review menu), keystrokes INPUT
run_pty() {
    local input="$1"
    run_env "$C/$L" "$C/$L.summary"
    script_cmd "$REPO/scripts" setup-user-claude
    : > "$C/$L.summary"
    "${E[@]}" python3 "$PTY" --input "$input" --log "$C/$L.out" -- "${X[@]}"
    echo $? > "$C/$L.rc"
}

# seed_home H: config.json -> the fixture dotprofile, a git identity
seed_home() {
    mkdir -p "$1/.aitools"
    printf '{"userRepoPath":"%s","machineAlias":"m1"}\n' "$DP" > "$1/.aitools/config.json"
    printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n' > "$1/.gitconfig"
}
# case_run NAME SEED_FN [FLAG]: a fresh HOME $C/$L seeded by SEED_FN, then one run
case_run() {
    C="$TMP_ROOT/$1"
    local seed="$2"
    mkdir -p "$C"
    H="$C/$L"
    seed_home "$H"
    "$seed"
    run_one "${3:-}"
}
rerun() {  # rerun [FLAG]: run again in the same HOME
    run_one "${1:-}"
}

rc() { cat "$C/${1:-$L}.rc"; }
row() { grep -qxF "$1" "$C/${2:-$L}.summary"; }                  # exact summary row
nondetail() { grep -F '|claude skills|' "$C/${1:-$L}.summary" | grep -v '^DETAIL' | tail -n 1; }
# status [LANG]: the tool's status, its last OK record (reference/logging.md 8.3:
# warnings and errors are records of their own, never the status)
status() { grep '^OK|claude skills|' "$C/${1:-$L}.summary" | tail -n 1; }
# nrows KIND [TOOL]: how many KIND (WARN, ERROR) records TOOL has: each warning
# and each error is recorded once
nrows() { grep -c "^$1|${2:-claude skills}|" "$C/$L.summary"; }
# err_reason WHAT_PREFIX: the reason field of the claude skills ERROR record whose
# WHAT starts with WHAT_PREFIX (the 4th field; reasons hold no "|")
err_reason() { grep -F "ERROR|claude skills|$1" "$C/$L.summary" | perl -ne 'chomp; my @f = split /\|/, $_, 4; print "$f[3]\n"'; }
S() { printf '%s' "$C/${1:-$L}/.claude/skills"; }                 # the deployed skills dir
# lognorm [LANG]: the run's log files, CR removed, every backslash a slash, the
# temp root (TMP_FORMS; case-insensitive) as <TMP>, so the expected texts are the
# ones the Windows harness (test-skills-fanout.ps1) matches too
lognorm() {
    local f
    for f in "$C/${1:-$L}/logs/"*.log; do
        [ -f "$f" ] || continue
        TMPF="$TMP_FORMS" perl -pe '
            BEGIN { @t = sort { length($b) <=> length($a) } grep { length } split /\n/, $ENV{TMPF} }
            s/\r//g; tr{\\}{/};
            for my $t (@t) { s/\Q$t\E/<TMP>/gi }
        ' "$f"
    done
}
logged() { lognorm "${2:-$L}" | grep -F -- "$1" >/dev/null; }      # in the run's log files (none: no match)
logged_re() { lognorm "${2:-$L}" | grep -E -- "$1" >/dev/null; }   # the same, an extended regex
bakdirs() { ls "$C/${1:-$L}/.claude" | grep -c '^skills\.bak\.'; }  # backup dirs beside ~/.claude/skills
DPN='<TMP>/aitools-tess'   # the fixture dotprofile as lognorm prints it

# tree_sig DIR: "<path> <md5> [x]" per file (x: executable); a backup file is
# "<path>.bak.TS (backup)", listed once however many there are (two runs in
# the same second share one backup name); symlinks are neither listed nor
# followed (checked explicitly)
tree_sig() {
    perl -MDigest::MD5=md5_hex -MFile::Find -e '
        my $root = shift; my %out;
        exit 0 unless -d $root;
        find({ no_chdir => 1, wanted => sub {
            my $rel = substr($_, length($root) + 1);
            return if $rel eq "";
            if (-l $_) { $File::Find::prune = 1; return }
            return unless -f $_;
            if ($rel =~ s/\.bak\.[0-9TZ-]+\z/.bak.TS/) { $out{"$rel (backup)"} = 1; return }
            open my $fh, "<:raw", $_ or die "cannot read $_: $!\n";
            local $/; my $c = <$fh>; close $fh;
            $out{"$rel " . md5_hex(defined $c ? $c : "") . (-x $_ ? " x" : "")} = 1;
        } }, $root);
        print "$_\n" for sort keys %out;
    ' "$1"
}
rows() { grep -E '^(ACTION\||[A-Z]+\|claude skills\|)' "$1" | LC_ALL=C sort; }

# golden_record NAME DIR ROWS_FN [EXTRA_FILE]: the run's exit code, the tree of DIR
# and its summary rows (ROWS_FN), HOME as "HOME", must equal golden/NAME.txt
golden_record() {
    local name="$1" dir="$2" rowsfn="$3" extra="${4:-}" f="$C/golden-$1.txt"
    {
        printf '# exit code\n'; rc
        printf '# skills tree (path md5 [x]; symlinks not listed)\n'; tree_sig "$dir"
        printf '# summary rows (ACTION and skills, sorted)\n'; "$rowsfn" "$C/$L.summary"
        if [ -n "$extra" ]; then printf '# extra\n'; cat "$extra"; fi
    } | HP="$C/$L" perl -pe '
        for my $h (grep { length } ($ENV{HP})) {
            (my $b = $h) =~ s{/}{\\}g;
            s/\Q$h\E/HOME/g; s/\Q$b\E/HOME/g;
        }
        # The same rules as Golden-Record in test-skills-fanout.ps1:
        # a path under HOME with slashes (the .ps1 lib joins with backslashes)
        s{HOME([\\/][^\s|"]*)}{my $r = $1; $r =~ tr{\\}{/}; "HOME$r"}ge;
        # the backup directory the run creates beside the skills dir
        s/(skills\.bak\.)[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{6}Z(?:-[0-9]+)?/$1<UTC>/g;
        # an error reason that is an OS message (BSD, GNU and .NET texts differ;
        # the inline checks assert it per platform): <OS error>
        s{^(ERROR\|[^|]*\|cannot create skills dir\|HOME/[^|:]*): .*$}{$1: <OS error>};
        s{^(ERROR\|[^|]*\|Cannot remove [^|]*)\|.*$}{$1|<OS error>};
        ' > "$f"
    check "golden $L: $name: exit code, tree, summary rows" "golden_match '$name.txt' '$f'"
}
# parity CASE [EXTRA_FILE]: the ~/.claude/skills record of the case (see golden_record)
parity() { golden_record "$1" "$(S)" rows "${2:-}"; }

# ---------------------------------------------------------------------------
# No harness skills: nothing deployed, ~/.claude/skills untouched, exit 0
# ---------------------------------------------------------------------------
seed_missing() { dskill mine SKILL.md 'mine'; }
case_run missing seed_missing
# No row: setup-user-skills (the fallback) owns the claude skills rows then (PR #125 N2)
check "missing: exit 0, no claude skills row, logged" "[ \"\$(rc)\" = 0 ] && ! grep -qF '|claude skills|' '$C/$L.summary' && grep -q 'No harness skills at .*setup-user-skills deploys skills' '$C/$L.out'"
check "missing: ~/.claude/skills untouched, no backup" "grep -qx mine '$(S)/mine/SKILL.md' && [ \"\$(ls '$(S)')\" = mine ] && [ \"\$(bakdirs)\" = 0 ]"
check "missing: the dotprofile's claude/skills is not deployed" "[ ! -e '$(S)/d1' ]"
parity missing

seed_empty() { mkdir -p "$H/.aitools/skills"; }
case_run empty seed_empty
check "empty: row n/a (no harness skills)" "[ \"\$(rc)\" = 0 ] && [ \"\$(nondetail)\" = 'OK|claude skills|n/a (no harness skills)' ]"
parity empty

# ---------------------------------------------------------------------------
# Fan-out: every source, nested files, filters, executable bit, preserved
# (third-party directory, firecrawl-style symlink), rerun, edit, --force
# ---------------------------------------------------------------------------
seed_fanout() {
    manifest 'd1|dotprofile' 'dup|shared' 'p1|aitools' 's1|shared'
    hskill s1 SKILL.md '## shared s1'
    hskill s1 tests/expected-behaviors.md 'nested'
    hskill s1 scripts/run.sh '#!/bin/sh'; chmod 755 "$H/.aitools/skills/s1/scripts/run.sh"
    hskill s1 SKILL.md.bak.2026-10-22T010203Z 'old s1'
    hskill s1 tests/X.BAK.1 'upper-case backup'
    hskill p1 SKILL.md '## project p1'
    hskill d1 SKILL.md '## dot d1'
    hskill dup SKILL.md '## dup shared'
    hskill old.bak.2026-10-25T000000Z SKILL.md 'a deploy-harness backup'
    hskill .hidden SKILL.md 'hidden'
    printf 'not a skill\n' > "$H/.aitools/skills/notes.txt"
    dskill mine SKILL.md 'mine'
    mkdir -p "$H/.agents/skills/firecrawl"; printf 'fc\n' > "$H/.agents/skills/firecrawl/SKILL.md"
    ln -s ../../.agents/skills/firecrawl "$H/.claude/skills/firecrawl"
}
case_run fanout seed_fanout
check "fanout: exit 0, row 6 added" "[ \"\$(rc)\" = 0 ] && [ \"\$(nondetail)\" = 'OK|claude skills|6 added' ]"
check "fanout: shared, aitools, dotprofile skills deployed" "grep -qx '## shared s1' '$(S)/s1/SKILL.md' && grep -qx '## project p1' '$(S)/p1/SKILL.md' && grep -qx '## dot d1' '$(S)/d1/SKILL.md' && grep -qx '## dup shared' '$(S)/dup/SKILL.md'"
check "fanout: nested files deployed" "grep -qx nested '$(S)/s1/tests/expected-behaviors.md' && [ -f '$(S)/s1/scripts/run.sh' ]"
check "fanout: executable bit copied" "[ -x '$(S)/s1/scripts/run.sh' ] && [ ! -x '$(S)/s1/SKILL.md' ]"
check "fanout: *.bak.* (any case), hidden, backup dirs and top-level files skipped" "[ ! -e '$(S)/s1/SKILL.md.bak.2026-10-22T010203Z' ] && [ ! -e '$(S)/s1/tests/X.BAK.1' ] && [ ! -e '$(S)/old.bak.2026-10-25T000000Z' ] && [ ! -e '$(S)/.hidden' ] && [ ! -e '$(S)/notes.txt' ]"
check "fanout: top-level file logged, manifest silent" "grep -q 'Ignoring non-skill file in harness skills: notes.txt' '$C/$L.out' && ! grep -q 'aitools-skills-manifest' '$C/$L.out'"
check "fanout: third-party skill preserved" "grep -qx mine '$(S)/mine/SKILL.md' && grep -q 'Preserved unmanaged skill: mine' '$C/$L.out'"
check "fanout: firecrawl symlink preserved, never followed" "[ -L '$(S)/firecrawl' ] && [ \"\$(readlink '$(S)/firecrawl')\" = ../../.agents/skills/firecrawl ] && grep -qx fc '$C/$L/.agents/skills/firecrawl/SKILL.md' && [ \"\$(ls '$C/$L/.agents/skills/firecrawl')\" = SKILL.md ] && grep -q 'Preserved unmanaged skill: firecrawl' '$C/$L.out'"
check "fanout: one item per file in DETAIL rows" "row 'DETAIL|claude skills|added: s1/SKILL.md' && row 'DETAIL|claude skills|added: s1/scripts/run.sh' && row 'DETAIL|claude skills|added: s1/tests/expected-behaviors.md'"
for lang in $L; do
    check "adopt map $lang: shared -> aitools shared/skills" "logged 'claude skills: s1/SKILL.md source=shared adopt=' $lang && logged '/shared/skills/s1/SKILL.md' $lang"
    check "adopt map $lang: aitools -> aitools .claude/skills" "logged 'claude skills: p1/SKILL.md source=aitools adopt=' $lang && logged '/.claude/skills/p1/SKILL.md' $lang"
    check "adopt map $lang: dotprofile -> none (dead dotprofile branch removed)" "logged 'claude skills: d1/SKILL.md source=dotprofile adopt=none' $lang"
    check "adopt map $lang: same name in shared and .claude, manifest shared -> shared" "logged_re 'claude skills: dup/SKILL\.md source=shared adopt=.*/aitools/shared/skills/dup/SKILL\.md\$' $lang"
    check "adopt map $lang: no repo file -> none" "logged 'claude skills: s1/tests/expected-behaviors.md source=shared adopt=none' $lang"
done
parity fanout
rerun
check "fanout rerun: row 6 verified, nothing written" "[ \"\$(nondetail)\" = 'OK|claude skills|6 verified' ] && [ -z \"\$(find '$(S)' -name '*.bak.*')\" ] && [ \"\$(bakdirs)\" = 0 ]"
parity fanout-rerun
printf '## shared s1\nlocal edit\n' > "$(S)/s1/SKILL.md"
rerun
# Local edits overwritten in a non-interactive run: a warning (logging.md 8.3), its
# own WARN record; the status stays OK (never recoloured)
check "fanout edited, non-interactive: overwritten, backup kept, OK status, one WARN record" "[ \"\$(status)\" = 'OK|claude skills|1 updated, 5 verified' ] && row 'WARN|claude skills|local edits overwritten (non-interactive run, backup kept): $(S)/s1/SKILL.md' && [ \"\$(nrows WARN)\" = 1 ] && grep -qx '## shared s1' '$(S)/s1/SKILL.md' && ls '$(S)/s1' | grep '^SKILL\.md\.bak\.' >/dev/null"
parity fanout-edited
printf '## shared s1\nlocal edit 2\n' > "$(S)/s1/SKILL.md"
rerun --force
# An overwrite the user asked for (--force) is info, not a warning (logging.md 8.3)
check "fanout --force: overwritten, OK status, no WARN record" "[ \"\$(rc)\" = 0 ] && grep -qx '## shared s1' '$(S)/s1/SKILL.md' && [ \"\$(status)\" = 'OK|claude skills|1 updated, 5 verified' ] && [ \"\$(nrows WARN)\" = 0 ] && grep -q 'Diff in .*/s1/SKILL.md -- overwriting (--force)' '$C/$L.out'"
parity fanout-force
chmod 644 "$(S)/s1/scripts/run.sh"
rerun
check "fanout: executable bit restored on a verified file" "[ -x '$(S)/s1/scripts/run.sh' ] && [ \"\$(nondetail)\" = 'OK|claude skills|6 verified' ]"
parity fanout-xbit

case_run fanout-dry seed_fanout --dry-run
check "fanout dry run: nothing written, row dry run" "[ \"\$(rc)\" = 0 ] && [ \"\$(nondetail)\" = 'OK|claude skills|dry run (no files written)' ] && [ ! -e '$(S)/s1' ] && grep -q 'DRY RUN\] Would create: s1/SKILL.md' '$C/$L.out'"
parity fanout-dry

# A skill name in DEST that is a symlink or a file: never written, WARN + ACTION
seed_kept() {
    manifest 'd1|dotprofile' 'p1|aitools' 's1|shared'
    hskill s1 SKILL.md '## shared s1'; hskill p1 SKILL.md '## project p1'; hskill d1 SKILL.md '## dot d1'
    mkdir -p "$H/.claude/skills" "$H/elsewhere/s1"; printf 'theirs\n' > "$H/elsewhere/s1/SKILL.md"
    ln -s ../../elsewhere/s1 "$H/.claude/skills/s1"
    printf 'a file\n' > "$H/.claude/skills/p1"
}
case_run kept seed_kept
check "kept: exit 0, OK status 1 added, one WARN record per kept name" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added' ] && [ \"\$(nrows WARN)\" = 2 ] && row 'WARN|claude skills|Kept p1: not a directory this fan-out owns ($(S)/p1 is a symlink or a file) -- the harness copy is not deployed; move it aside to get the aitools copy' && row 'WARN|claude skills|Kept s1: not a directory this fan-out owns ($(S)/s1 is a symlink or a file) -- the harness copy is not deployed; move it aside to get the aitools copy'"
check "kept: symlink and file untouched" "[ -L '$(S)/s1' ] && grep -qx theirs '$C/$L/elsewhere/s1/SKILL.md' && [ \"\$(ls '$C/$L/elsewhere/s1')\" = SKILL.md ] && grep -qx 'a file' '$(S)/p1'"
check "kept: ACTION row names both" "row 'ACTION||Claude Code skills in ~/.claude/skills not updated (a symlink or a file, not a directory the fan-out owns): p1, s1 -- move them aside to get the aitools copy'"
parity kept

# ---------------------------------------------------------------------------
# Retired skills: pruned only when the copy holds the harness copy's files
# ---------------------------------------------------------------------------
seed_retired() {
    manifest '[r]|retired' 'a|shared' 'gone|retired' 'mine2|retired' 'old|retired'
    hskill a SKILL.md 'skill a'
    hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'          # deploy-harness retired it (backup, removed)
    hskill gone.bak.2026-10-25T000000Z tests/x.md 'gx'
    hskill old SKILL.md 'old'                                   # retired, but still in ~/.aitools/skills
    hskill '[r].bak.2026-10-25T000000Z' SKILL.md 'r'
    dskill gone SKILL.md 'gone'; dskill gone tests/x.md 'gx'; dskill gone SKILL.md.bak.2026-01-01T000000Z 'an old backup'
    dskill gone .DS_Store 'finder junk'; dskill gone tests/Thumbs.db 'explorer junk'   # never block the prune
    local i
    for i in 1 2 3 4 5 6; do dskill "../skills.bak.2026-01-0${i}T000000Z/old$i" SKILL.md "old backup $i"; done
    dskill old SKILL.md 'old'
    dskill mine2 SKILL.md 'my own'
    dskill '[r]' SKILL.md 'r'
}
case_run retired seed_retired
KEPT_MINE2='WARN|claude skills|Kept mine2: the skills manifest retires mine2, but this directory matches no harness copy (it may be your own) -- Claude Code still loads it; delete it if it is an old fan-out copy'
check "retired: exit 0, OK status 1 added, 3 removed; the kept dir is one WARN record" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 3 removed' ] && row '$KEPT_MINE2' && [ \"\$(nrows WARN)\" = 1 ]"
check "retired: copies removed from ~/.claude/skills" "[ ! -e '$(S)/gone' ] && [ ! -e '$(S)/old' ] && [ ! -e '$(S)/[r]' ]"
check "retired: OS junk files did not block the prune; the backup keeps them" "b=\$(ls -d '$C/$L/.claude/'skills.bak.* | LC_ALL=C sort | tail -n 1) && [ -f \"\$b/gone/.DS_Store\" ] && [ -f \"\$b/gone/tests/Thumbs.db\" ]"
check "retired: the newest backup dir beside ~/.claude/skills holds them" "b=\$(ls -d '$C/$L/.claude/'skills.bak.* | LC_ALL=C sort | tail -n 1) && grep -qx gone \"\$b/gone/SKILL.md\" && grep -qx gx \"\$b/gone/tests/x.md\" && grep -qx old \"\$b/old/SKILL.md\" && grep -qx r \"\$b/[r]/SKILL.md\""
check "retired: backups beside ~/.claude/skills pruned to the newest 5" "[ \"\$(bakdirs)\" = 5 ] && [ ! -e '$C/$L/.claude/skills.bak.2026-01-01T000000Z' ] && [ ! -e '$C/$L/.claude/skills.bak.2026-01-02T000000Z' ] && [ -d '$C/$L/.claude/skills.bak.2026-01-03T000000Z' ] && grep -q 'Pruned old backup' '$C/$L.out'"
check "retired: removals in DETAIL rows" "row 'DETAIL|claude skills|removed: gone' && row 'DETAIL|claude skills|removed: old' && row 'DETAIL|claude skills|removed: [r]'"
check "retired: a retired skill still in ~/.aitools/skills is not fanned out" "grep -q 'Not fanned out: old (retired in the skills manifest)' '$C/$L.out' && ! row 'DETAIL|claude skills|added: old/SKILL.md'"
check "retired: user dir with a retired name kept, ACTION row" "grep -qx 'my own' '$(S)/mine2/SKILL.md' && row 'ACTION||Claude Code still loads retired skills in ~/.claude/skills: mine2 -- delete them unless you wrote them'"
parity retired
case_run retired-dry seed_retired --dry-run
check "retired dry run: nothing removed, OK status dry run, the kept dir one WARN record, removal previewed" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|dry run (no files written)' ] && row '$KEPT_MINE2' && [ \"\$(nrows WARN)\" = 1 ] && [ -d '$(S)/gone' ] && [ -d '$(S)/old' ] && [ ! -e '$(S)/a' ] && [ \"\$(bakdirs)\" = 6 ] && grep -q 'DRY RUN\] Would back up and remove gone' '$C/$L.out'"
parity retired-dry

# A retired name whose copy differs only in case (Gone for gone)
seed_retired_case() {
    manifest 'a|shared' 'gone|retired'
    hskill a SKILL.md 'skill a'
    hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'
    dskill Gone SKILL.md 'gone'
}
case_run retired-case seed_retired_case
check "retired, case differs: found and removed under its own name" "[ \"\$(rc)\" = 0 ] && [ \"\$(nondetail)\" = 'OK|claude skills|1 added, 1 removed' ] && [ ! -e '$(S)/Gone' ] && row 'DETAIL|claude skills|removed: Gone'"
parity retired-case

# A retired copy with one file changed by the user, or with a symlink inside: kept
seed_retired_mod() {
    manifest 'a|shared' 'gone|retired'
    hskill a SKILL.md 'skill a'
    hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'
    dskill gone SKILL.md 'gone, edited by me'
}
case_run retired-mod seed_retired_mod
check "retired, user-modified: kept, OK status, one WARN record, ACTION row" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added' ] && row 'WARN|claude skills|Kept gone: the skills manifest retires gone, but this directory matches no harness copy (it may be your own) -- Claude Code still loads it; delete it if it is an old fan-out copy' && [ \"\$(nrows WARN)\" = 1 ] && grep -qx 'gone, edited by me' '$(S)/gone/SKILL.md' && row 'ACTION||Claude Code still loads retired skills in ~/.claude/skills: gone -- delete them unless you wrote them'"
check "retired, user-modified: not counted again as preserved" "! grep -q 'Preserved unmanaged skill: gone' '$C/$L.out' && grep -q 'Skills (claude skills): 1 added, 0 preserved' '$C/$L.out'"
parity retired-mod

# A retired copy holding a directory symlink (a junction in the .ps1 harness),
# its files otherwise the harness copy's (PR #291 review N1 for this prune; RFI
# d8de-24): not the fan-out's copy -- kept, one WARN, ACTION, no ERROR, no
# backup dir, the link never followed. The .sh needs no code for it (cp -R
# copies a link as a link and fanout_dir_matches rejects it); golden record
# shared with the .ps1 harness (symlinks are not listed).
seed_retired_link() {
    manifest 'a|shared' 'old|retired'
    hskill a SKILL.md 'skill a'
    hskill old.bak.2026-10-25T000000Z SKILL.md 'old'; hskill old.bak.2026-10-25T000000Z refs/r.md 'ref'
    dskill old SKILL.md 'old'
    mkdir -p "$H/elsewhere/refs"; printf 'ref\n' > "$H/elsewhere/refs/r.md"
    ln -s ../../../elsewhere/refs "$H/.claude/skills/old/refs"
}
case_run retired-link seed_retired_link
KEPT_OLD='WARN|claude skills|Kept old: the skills manifest retires old, but this directory matches no harness copy (it may be your own) -- Claude Code still loads it; delete it if it is an old fan-out copy'
check "retired, copy holding a symlink: kept, OK status 1 added, one WARN record, ACTION, no ERROR, no backup dir" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added' ] && row '$KEPT_OLD' && [ \"\$(nrows WARN)\" = 1 ] && [ \"\$(nrows ERROR)\" = 0 ] && row 'ACTION||Claude Code still loads retired skills in ~/.claude/skills: old -- delete them unless you wrote them' && [ \"\$(bakdirs)\" = 0 ]"
check "retired, copy holding a symlink: the link kept and never followed, its target untouched" "[ -L '$(S)/old/refs' ] && grep -qx ref '$C/$L/elsewhere/refs/r.md' && [ \"\$(ls '$C/$L/elsewhere/refs')\" = r.md ] && grep -qx old '$(S)/old/SKILL.md'"
parity retired-link

# A retired copy holding a read-only file (chmod 444 here; the ReadOnly
# attribute in the .ps1 harness, PR #291 review N9; RFI d8de-24): removed after
# its verified backup, and an old backup holding a read-only file is rotated
# out; no WARN, no ERROR. The .sh needs no code for it: rm -rf removes a
# read-only file in a writable directory.
seed_retired_readonly() {
    manifest 'a|shared' 'gone|retired'
    hskill a SKILL.md 'skill a'
    hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'; hskill gone.bak.2026-10-25T000000Z ro.md 'read-only'
    dskill gone SKILL.md 'gone'; dskill gone ro.md 'read-only'
    chmod 444 "$H/.claude/skills/gone/ro.md"
    local i
    for i in 1 2 3 4 5; do dskill "../skills.bak.2026-01-0${i}T000000Z/old$i" SKILL.md "old backup $i"; done
    chmod 444 "$H/.claude/skills.bak.2026-01-01T000000Z/old1/SKILL.md"
}
case_run retired-readonly seed_retired_readonly
check "retired, copy holding a read-only file: removed, OK status 1 added, 1 removed, no WARN, no ERROR" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 1 removed' ] && [ \"\$(nrows WARN)\" = 0 ] && [ \"\$(nrows ERROR)\" = 0 ] && [ ! -e '$(S)/gone' ] && row 'DETAIL|claude skills|removed: gone'"
check "retired, copy holding a read-only file: the backup holds it; the old backup holding one rotated out (newest 5 kept)" "b=\$(ls -d '$C/$L/.claude/'skills.bak.* | LC_ALL=C sort | tail -n 1) && grep -qx 'read-only' \"\$b/gone/ro.md\" && [ \"\$(bakdirs)\" = 5 ] && [ ! -e '$C/$L/.claude/skills.bak.2026-01-01T000000Z' ] && [ -d '$C/$L/.claude/skills.bak.2026-01-02T000000Z' ] && grep -q 'Pruned old backup' '$C/$L.out' && ! grep -q 'Could not prune' '$C/$L.out'"
parity retired-readonly

# The backup of a retired copy fails (a cp stub fails every copy into
# skills.bak.*; PR #291 review N3 for this prune; RFI d8de-24): the copy stays,
# one ERROR, no old backup rotated out and no new backup dir left
RBAKFAIL_STUB="$TMP_ROOT/cp-rbakfail-stub"
mkdir -p "$RBAKFAIL_STUB"
printf '%s\n' '#!/usr/bin/env bash' \
    'for a in "$@"; do case "$a" in *skills.bak.*) printf "cp: %s: injected failure\n" "$a" >&2; exit 1 ;; esac; done' \
    'exec /bin/cp "$@"' > "$RBAKFAIL_STUB/cp"
chmod +x "$RBAKFAIL_STUB/cp"
seed_retired_bakfail() {
    manifest 'a|shared' 'gone|retired'
    hskill a SKILL.md 'skill a'
    hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'
    dskill gone SKILL.md 'gone'
    local i
    for i in 1 2 3 4 5; do dskill "../skills.bak.2026-01-0${i}T000000Z/old$i" SKILL.md "old backup $i"; done
}
RUN_PATH_PRE="$RBAKFAIL_STUB"
case_run retired-bakfail seed_retired_bakfail
RUN_PATH_PRE=""
check "retired, backup fails: exit 1, copy kept, one ERROR, OK status 1 added, 1 failed" "[ \"\$(rc)\" = 1 ] && grep -qx gone '$(S)/gone/SKILL.md' && [ \"\$(nrows ERROR)\" = 1 ] && grep -qF 'ERROR|claude skills|Not removed: gone (retired skill)|' '$C/$L.summary' && row 'DETAIL|claude skills|failed: gone' && [ \"\$(status)\" = 'OK|claude skills|1 added, 1 failed' ]"
check "retired, backup fails: no old backup rotated out, no new backup dir left" "[ \"\$(bakdirs)\" = 5 ] && [ -d '$C/$L/.claude/skills.bak.2026-01-01T000000Z' ] && [ -z \"\$(ls '$C/$L/.claude' | grep '^skills\\.bak\\.' | grep -v '^skills\\.bak\\.2026-01-0[1-5]T000000Z\$')\" ] && ! grep -q 'Pruned old backup' '$C/$L.out'"

# A retired copy that cannot be fully removed (a read-only subdirectory): failed,
# the error names the backup, not counted as preserved; backup modes as in sh
if $CAN_CHMOD_READ; then
    seed_rmfail() {
        manifest 'a|shared' 'gone|retired'
        hskill a SKILL.md 'skill a'
        hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'; hskill gone.bak.2026-10-25T000000Z sub/x.md 'gx'
        dskill gone SKILL.md 'gone'; dskill gone sub/x.md 'gx'
        chmod 555 "$H/.claude/skills/gone/sub"
    }
    case_run rmfail seed_rmfail
    # The failure is one ERROR record at the source (WHAT names the backup, REASON
    # is rm's output); the tracker's OK status counts it (logging.md 8.3)
    check "retired, cannot remove: exit 1, OK status 1 added, 1 failed, one ERROR record naming the backup" "[ \"\$(rc)\" = 1 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 1 failed' ] && [ \"\$(nrows ERROR)\" = 1 ] && grep -E '^ERROR\|claude skills\|Cannot remove $(S)/gone \(retired skill; it may be partly removed; backup in $C/$L/\.claude/skills\.bak\.[0-9TZ-]+/gone\)\|' '$C/$L.summary' >/dev/null && grep -q 'Cannot remove .*gone (retired skill; it may be partly removed; backup in .*skills\.bak\..*/gone)' '$C/$L.out'"
    # The reason is rm's own output (the golden record holds <OS error>): BSD rm
    # names each path it could not remove; GNU rm words it differently, but both
    # report the denied unlink with strerror(EACCES)
    if [ "$TEST_PLATFORM" = macos ]; then
        check "retired, cannot remove: reason is BSD rm's output, one line per path" "[ \"\$(err_reason 'Cannot remove ')\" = 'rm: $(S)/gone/sub/x.md: Permission denied; rm: $(S)/gone/sub: Directory not empty; rm: $(S)/gone: Directory not empty' ]"
    else
        check "retired, cannot remove: reason is rm's output (Permission denied for gone/sub/x.md)" "err_reason 'Cannot remove ' | grep -E '^rm: .*gone/sub/x\.md.*: Permission denied' >/dev/null"
    fi
    check "retired, cannot remove: not counted again as preserved" "! grep -q 'Preserved unmanaged skill: gone' '$C/$L.out'"
    # The backup directory's mode (sh = ps before; now part of the golden record)
    b=$(ls -d "$C/$L/.claude/"skills.bak.* | LC_ALL=C sort | tail -n 1)
    perl -e 'printf "backup gone/sub mode %o\n", (stat shift)[2] & 07777' "$b/gone/sub" > "$C/bakmode"
    check "retired, cannot remove: backup directory mode recorded" "[ -s '$C/bakmode' ]"
    parity rmfail "$C/bakmode"

    # ~/.claude/skills writable but not listable: ACTION row, preserved count unknown
    seed_unlisted() {
        manifest 'a|shared' 'gone|retired'
        hskill a SKILL.md 'skill a'
        hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'
        dskill gone SKILL.md 'gone'; dskill mine SKILL.md 'mine'
        chmod 300 "$H/.claude/skills"
    }
    case_run unlisted seed_unlisted
    chmod 755 "$C/$L/.claude/skills"
    check "unlisted DEST: ACTION row, preserved count unknown, retired copy kept" "[ \"\$(rc)\" = 0 ] && row 'ACTION||Claude Code skills in ~/.claude/skills cannot be listed: retired skills not checked and other skills not counted -- check its permissions' && grep -q 'preserved count unknown (cannot list)' '$C/$L.out' && [ -d '$(S)/gone' ]"
    parity unlisted
else
    skip "retired removal failure and unlisted DEST (root)"
fi

# ---------------------------------------------------------------------------
# Manifest absent, bad header, invalid lines, unreadable
# ---------------------------------------------------------------------------
seed_nomanifest() { hskill a SKILL.md 'skill a'; hskill b SKILL.md 'skill b'; }
case_run nomanifest seed_nomanifest
check "no manifest: everything fanned out, adopt not offered" "[ \"\$(rc)\" = 0 ] && [ \"\$(nondetail)\" = 'OK|claude skills|2 added' ] && grep -q 'No skills manifest' '$C/$L.out' && logged 'claude skills: a/SKILL.md source=unknown adopt=none'"
parity nomanifest

seed_badheader() {
    mkdir -p "$H/.aitools/skills"
    printf '# aitools skills manifest v2\nx\tretired\n' > "$H/.aitools/skills/.aitools-skills-manifest"
    hskill a SKILL.md 'skill a'; hskill x.bak.2026-10-25T000000Z SKILL.md 'x'; dskill x SKILL.md 'x'
}
case_run badheader seed_badheader
check "bad header: fanned out, nothing retired, OK status, one WARN record + ACTION" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added' ] && [ -d '$(S)/x' ] && [ \"\$(nrows WARN)\" = 1 ] && row 'WARN|claude skills|Skills manifest $C/$L/.aitools/skills/.aitools-skills-manifest: the first line is not \"# aitools skills manifest v1\" -- every skill fanned out, none retired, adopt not offered -- Run aitools to rebuild ~/.aitools/skills and its manifest' && row 'ACTION||Run aitools to rebuild ~/.aitools/skills and its manifest'"
parity badheader

seed_invalid() { manifest '.dot|shared' 'a|unknown' 'b|shared'; hskill a SKILL.md 'skill a'; hskill b SKILL.md 'skill b'; }
case_run invalid seed_invalid
check "invalid lines: one WARN record per ignored line, the ACTION once, OK status, skills still fanned out" "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|2 added' ] && [ \"\$(nrows WARN)\" = 2 ] && row 'WARN|claude skills|Skills manifest $C/$L/.aitools/skills/.aitools-skills-manifest: line ignored: .dot<TAB>shared -- Run aitools to rebuild ~/.aitools/skills and its manifest' && row 'WARN|claude skills|Skills manifest $C/$L/.aitools/skills/.aitools-skills-manifest: line ignored: a<TAB>unknown -- Run aitools to rebuild ~/.aitools/skills and its manifest' && [ \"\$(grep -c '^ACTION|' '$C/$L.summary')\" = 1 ] && grep -q 'line ignored: .dot<TAB>shared' '$C/$L.out' && logged 'claude skills: a/SKILL.md source=unknown adopt=none'"
parity invalid

if $CAN_CHMOD_READ; then
    seed_unreadable() { hskill a SKILL.md 'skill a'; chmod 000 "$H/.aitools/skills"; }
    case_run unreadable seed_unreadable
    check "unreadable harness dir: one ERROR record with its reason, no status, exit 1" "[ \"\$(rc)\" = 1 ] && [ \"\$(nondetail)\" = 'ERROR|claude skills|cannot read harness skills|cannot list $C/$L/.aitools/skills: permission denied' ] && [ \"\$(nrows ERROR)\" = 1 ] && [ -z \"\$(status)\" ]"
    parity unreadable
    chmod 755 "$C/$L/.aitools/skills"

    seed_manifest_unreadable() { manifest 'a|shared'; hskill a SKILL.md 'skill a'; chmod 000 "$H/.aitools/skills/.aitools-skills-manifest"; }
    case_run manifest-unreadable seed_manifest_unreadable
    # The reason ends in perl's $! (strerror(EACCES)): "Permission denied" on macOS and glibc alike
    check "unreadable manifest: skills fanned out, one ERROR record with its reason, OK status counts it failed, exit 1" "[ \"\$(rc)\" = 1 ] && [ -f '$(S)/a/SKILL.md' ] && row 'ERROR|claude skills|cannot read skills manifest|$C/$L/.aitools/skills/.aitools-skills-manifest: cannot read $C/$L/.aitools/skills/.aitools-skills-manifest: Permission denied -- every skill fanned out, none retired' && [ \"\$(nrows ERROR)\" = 1 ] && row 'DETAIL|claude skills|failed: .aitools-skills-manifest' && [ \"\$(status)\" = 'OK|claude skills|1 added, 1 failed' ]"
    parity manifest-unreadable
else
    skip "unreadable harness dir and manifest (root)"
fi

# ---------------------------------------------------------------------------
# Adopt (pty) and abort (pty); package payload (no .git)
# ---------------------------------------------------------------------------
if $HAVE_PTY; then
    C="$TMP_ROOT/fanout"
    for lang in $L; do
        printf '## shared s1\nmy edit %s\n' "$lang" > "$C/$lang/.claude/skills/s1/SKILL.md"
        printf '## project p1\nmy edit %s\n' "$lang" > "$C/$lang/.claude/skills/p1/SKILL.md"
        run_pty 'a\na\n'
        check "adopt $lang: shared skill written to the aitools working tree" "grep -qx 'my edit $lang' '$A/shared/skills/s1/SKILL.md'"
        check "adopt $lang: aitools skill written to the aitools working tree" "grep -qx 'my edit $lang' '$A/.claude/skills/p1/SKILL.md'"
        check "adopt $lang: DETAIL rows" "row 'DETAIL|claude skills|accept & adopt: s1/SKILL.md' $lang && row 'DETAIL|claude skills|accept & adopt: p1/SKILL.md' $lang"
        # abort: exit 2 from the library, no claude skills row, the local file kept
        printf '## shared s1\nlocal %s\n' "$lang" > "$C/$lang/.claude/skills/s1/SKILL.md"
        run_pty 'x\n'
        check "abort $lang: exit 2, no claude skills row, local file kept" "[ \"\$(rc $lang)\" = 2 ] && [ -z \"\$(nondetail $lang)\" ] && grep -qx 'local $lang' '$C/$lang/.claude/skills/s1/SKILL.md'"
    done
else
    # In CI a missing pty backend is a broken runner, not a reason to pass
    if [ -n "${CI:-}" ]; then
        printf 'FAIL adopt and abort on a pty (%s; required under CI)\n' "$NO_PTY_WHY"; FAIL=$((FAIL + 1))
    else
        skip "adopt and abort on a pty ($NO_PTY_WHY)"
    fi
fi
printf '## shared s1\n' > "$A/shared/skills/s1/SKILL.md"
printf '## project p1\n' > "$A/.claude/skills/p1/SKILL.md"

seed_payload() {
    manifest 'd1|dotprofile' 'p1|aitools' 's1|shared'
    hskill s1 SKILL.md '## shared s1'; hskill p1 SKILL.md '## project p1'; hskill d1 SKILL.md '## dot d1'
}
REPO="$PAYLOAD"
case_run payload seed_payload
REPO="$A"
for lang in $L; do
    check "payload $lang: no adopt into a checkout without .git" "logged 'claude skills: s1/SKILL.md source=shared adopt=none' $lang && logged 'claude skills: p1/SKILL.md source=aitools adopt=none' $lang && logged 'claude skills: d1/SKILL.md source=dotprofile adopt=none' $lang"
done
parity payload

# ---------------------------------------------------------------------------
# Names: [ ] in a name, case-only duplicates, dangling symlink; DEST not creatable
# ---------------------------------------------------------------------------
seed_bracket() { manifest '[x]|shared'; hskill '[x]' SKILL.md 'bracket'; hskill '[x]' 'a*b?.md' 'glob chars'; }
case_run bracket seed_bracket
check "bracket name: deployed" "[ \"\$(nondetail)\" = 'OK|claude skills|2 added' ] && grep -qx bracket '$(S)/[x]/SKILL.md' && grep -qx 'glob chars' '$(S)/[x]/a*b?.md'"
rerun
check "bracket name: rerun verified" "[ \"\$(nondetail)\" = 'OK|claude skills|2 verified' ]"
parity bracket

# Non-text files (a NUL byte; invalid UTF-8): copied byte for byte, never corrupted
seed_binary() {
    manifest 'b|shared'
    hskill b SKILL.md 'skill b'
    printf 'PNG\000\001\002 bytes\n' > "$H/.aitools/skills/b/img.bin"
    printf '\377\376latin1 \351\n' > "$H/.aitools/skills/b/latin.txt"
}
case_run binary seed_binary
check "binary: exit 0, row 3 added, bytes identical" "[ \"\$(rc)\" = 0 ] && [ \"\$(nondetail)\" = 'OK|claude skills|3 added' ] && cmp -s '$C/$L/.aitools/skills/b/img.bin' '$(S)/b/img.bin' && cmp -s '$C/$L/.aitools/skills/b/latin.txt' '$(S)/b/latin.txt'"
parity binary
rerun
check "binary rerun: row 3 verified" "[ \"\$(nondetail)\" = 'OK|claude skills|3 verified' ]"
printf 'changed\000\n' > "$(S)/b/img.bin"
rerun
check "binary edited: overwritten byte for byte, backup kept" "[ \"\$(nondetail)\" = 'OK|claude skills|1 updated, 2 verified' ] && cmp -s '$C/$L/.aitools/skills/b/img.bin' '$(S)/b/img.bin' && ls '$(S)/b' | grep '^img\.bin\.bak\.' >/dev/null && ! ls '$(S)/b' | grep 'aitools-tmp' >/dev/null"
parity binary-edited

# Strict UTF-8 in both languages (review R1): each of these is binary in sh and
# ps; a valid multi-byte file and a noncharacter stay text
seed_utf8edge() {
    manifest 'u|shared'
    hskill u SKILL.md 'skill u'
    printf 'a\355\240\200b\n' > "$H/.aitools/skills/u/surrogate.txt"       # ED A0 80: U+D800
    printf 'a\364\220\200\200b\n' > "$H/.aitools/skills/u/above-max.txt"   # F4 90 80 80: > U+10FFFF
    printf 'a\377b\n' > "$H/.aitools/skills/u/ff.txt"                      # FF
    printf 'a\300\257b\n' > "$H/.aitools/skills/u/overlong.txt"            # C0 AF: overlong "/"
    printf 'a\342\202\n' > "$H/.aitools/skills/u/truncated.txt"            # E2 82 then a newline
    printf 'caf\303\251 \342\202\254\n' > "$H/.aitools/skills/u/valid.txt" # valid: e-acute, euro
    printf 'a\357\277\276b\n' > "$H/.aitools/skills/u/nonchar.txt"         # EF BF BE: U+FFFE (valid UTF-8)
}
case_run utf8edge seed_utf8edge
for lang in $L; do
    for f in surrogate above-max ff overlong truncated; do
        check "utf8 strict $lang: $f.txt copied as binary, bytes identical" "logged 'Created: u/$f.txt (binary)' $lang && cmp -s '$C/$lang/.aitools/skills/u/$f.txt' '$C/$lang/.claude/skills/u/$f.txt'"
    done
    for f in valid nonchar; do
        check "utf8 strict $lang: $f.txt is text (review path)" "logged 'Created: u/$f.txt ->' $lang && ! logged 'Created: u/$f.txt (binary)' $lang"
    done
done
parity utf8edge

# Large valid UTF-8 files stay text in sh as in ps (review NB1: one anchored
# regex with (...)* hit perl's repeat limit and called them binary)
seed_utf8large() {
    manifest 'w|shared'
    hskill w SKILL.md 'skill w'
    perl -e 'print "\303\251" x 100000, "\n"' > "$H/.aitools/skills/w/eacute.txt"   # 200 KB of e-acute
    perl -e 'print "a\303\251" x 40000, "\n"' > "$H/.aitools/skills/w/mixed.txt"    # 120 KB, ASCII between
    perl -e 'print "a\303\251" x 40000, "\377\n"' > "$H/.aitools/skills/w/badtail.txt"  # the same, FF at the end
}
case_run utf8large seed_utf8large
for lang in $L; do
    for f in eacute mixed; do
        check "utf8 large $lang: $f.txt is text (review path), bytes identical" "logged 'Created: w/$f.txt ->' $lang && ! logged 'Created: w/$f.txt (binary)' $lang && cmp -s '$C/$lang/.aitools/skills/w/$f.txt' '$C/$lang/.claude/skills/w/$f.txt'"
    done
    check "utf8 large $lang: badtail.txt (invalid byte after 120 KB) is binary" "logged 'Created: w/badtail.txt (binary)' $lang && cmp -s '$C/$lang/.aitools/skills/w/badtail.txt' '$C/$lang/.claude/skills/w/badtail.txt'"
done
parity utf8large

# Names Claude Code owns (synced, anthropic-skills*): never written, never removed
seed_reserved() {
    manifest 'a|shared' 'anthropic-skills-old|retired'
    hskill a SKILL.md 'skill a'
    hskill synced SKILL.md 'not ours to write'
    hskill Anthropic-Skills-pack SKILL.md 'not ours either'
    hskill anthropic-skills-old.bak.2026-10-25T000000Z SKILL.md 'o'
    dskill synced keep.txt 'theirs'
    dskill anthropic-skills-old SKILL.md 'o'
}
case_run reserved seed_reserved
check "reserved: exit 1, one ERROR record per name, OK status 1 added, 2 failed, failed DETAIL rows" "[ \"\$(rc)\" = 1 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 2 failed' ] && [ \"\$(nrows ERROR)\" = 2 ] && row 'ERROR|claude skills|Not fanned out: synced|a reserved skills directory name (synced and anthropic-skills* belong to Claude Code) -- rename the harness skill' && row 'ERROR|claude skills|Not fanned out: Anthropic-Skills-pack|a reserved skills directory name (synced and anthropic-skills* belong to Claude Code) -- rename the harness skill' && row 'DETAIL|claude skills|failed: synced' && row 'DETAIL|claude skills|failed: Anthropic-Skills-pack'"
check "reserved: nothing written into or removed from them" "[ ! -e '$(S)/synced/SKILL.md' ] && grep -qx theirs '$(S)/synced/keep.txt' && [ ! -e '$(S)/Anthropic-Skills-pack' ] && grep -qx o '$(S)/anthropic-skills-old/SKILL.md' && [ -f '$(S)/a/SKILL.md' ] && ! row 'DETAIL|claude skills|removed: anthropic-skills-old'"
parity reserved

if $CASE_SENSITIVE_FS; then
    seed_dupcase() { hskill a SKILL.md 'lower'; hskill A SKILL.md 'upper'; }
    case_run dupcase seed_dupcase
    check "case-only duplicate: the first wins, the second one ERROR record, OK status 1 added, 1 failed" "[ \"\$(rc)\" = 1 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 1 failed' ] && [ \"\$(nrows ERROR)\" = 1 ] && grep -E '^ERROR\|claude skills\|Skipped duplicate: [aA]\|a harness skill whose name differs only in case was already fanned out\$' '$C/$L.summary' >/dev/null"
    # No golden record: only a case-sensitive file system (Linux) builds this
    # fixture, so the Windows harness never runs it and the macOS run that writes
    # the golden files cannot produce one
else
    skip "case-only duplicate (case-insensitive file system)"
fi

seed_broken() { hskill a SKILL.md 'skill a'; ln -s "$H/nowhere" "$H/.aitools/skills/broken"; }
case_run broken seed_broken
check "dangling symlink: one ERROR record, OK status 1 added, 1 failed, others deployed" "[ \"\$(rc)\" = 1 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 1 failed' ] && [ \"\$(nrows ERROR)\" = 1 ] && row 'ERROR|claude skills|Failed: broken|dangling symlink in $C/$L/.aitools/skills' && [ -f '$(S)/a/SKILL.md' ] && row 'DETAIL|claude skills|failed: broken'"
parity broken

# ~/.claude/skills cannot be created (a file is in the way): ERROR row, exit 1,
# the script still reaches its exit footer
seed_nocreate() { hskill a SKILL.md 'skill a'; mkdir -p "$H/.claude"; printf 'not a dir\n' > "$H/.claude/skills"; }
case_run nocreate seed_nocreate
check "cannot create skills dir: one ERROR record, exit 1, file untouched" "[ \"\$(rc)\" = 1 ] && [ \"\$(nrows ERROR)\" = 1 ] && [ -z \"\$(status)\" ] && grep -F 'ERROR|claude skills|cannot create skills dir|$(S): ' '$C/$L.summary' >/dev/null && grep -qx 'not a dir' '$C/$L/.claude/skills' && grep -q 'FAILED with' '$C/$L.out'"
# The reason is mkdir's own message after the path (the golden record holds
# <OS error>): BSD mkdir prints "mkdir: <path>: File exists"; GNU mkdir words it
# differently, but both end in strerror(EEXIST)
if [ "$TEST_PLATFORM" = macos ]; then
    check "cannot create skills dir: reason is the path and BSD mkdir's message" "[ \"\$(err_reason 'cannot create skills dir')\" = '$(S): mkdir: $(S): File exists' ]"
else
    check "cannot create skills dir: reason is the path and mkdir's message (File exists)" "err_reason 'cannot create skills dir' | grep -E '^$(S): mkdir: .*File exists\$' >/dev/null"
fi
parity nocreate
case_run nocreate-dry seed_nocreate --dry-run
check "cannot create skills dir, dry run: the same error (WHAT) as the real run, the reason marked DRY RUN" "[ \"\$(rc)\" = 1 ] && [ \"\$(nondetail)\" = 'ERROR|claude skills|cannot create skills dir|$(S) (a file is in the way) [DRY RUN]' ] && [ \"\$(nrows ERROR)\" = 1 ] && grep -qx 'not a dir' '$C/$L/.claude/skills'"
parity nocreate-dry

# ---------------------------------------------------------------------------
# The real deploy-harness (FO-2) fills ~/.aitools/skills from this checkout's
# shared/skills only (not .claude/skills, not the fixture dotprofile's
# claude/skills; commander 2026-11-06); the fan-out deploys every non-retired
# skill it lists
# ---------------------------------------------------------------------------
seed_real() {
    # deploy-harness.sh from this checkout, into $H
    run_env "$H" "$C/dh.summary" AITOOLS_LOG_DIR="$H/logs-dh"
    script_cmd "$ROOT/scripts" deploy-harness
    "${E[@]}" "${X[@]}" --skip-config --force < /dev/null > "$C/dh.out" 2>&1
    echo $? > "$C/dh.rc"
}
case_run real seed_real
check "real harness: deploy-harness wrote the skills manifest" "[ \"\$(cat '$C/dh.rc')\" = 0 ] && head -n 1 '$C/$L/.aitools/skills/.aitools-skills-manifest' | grep -x '# aitools skills manifest v1' >/dev/null || { tail -n 20 '$C/dh.out'; false; }"
perl -ne 'next if $. == 1; s/\r?\n\z//; my ($n, $s) = split /\t/; print "$n\n" if $s ne "retired"' "$C/$L/.aitools/skills/.aitools-skills-manifest" > "$C/names"
check "real harness: every listed skill fanned out with its SKILL.md" "[ -s '$C/names' ] && ! while IFS= read -r n; do [ -f '$(S)/'\"\$n\"/SKILL.md ] || { echo \"missing: \$n\"; exit 0; }; done < '$C/names' | grep missing >/dev/null"
check "real harness: manifest lists shared skills only" \
    "perl -ne 'next if \$. == 1; \$bad = 1 unless /\\tshared\\r?\$/; END { exit(\$bad ? 1 : 0) }' '$C/$L/.aitools/skills/.aitools-skills-manifest'"
check "real harness: the dotprofile skill is neither listed nor deployed" "! grep -qx d1 '$C/names' && [ ! -e '$(S)/d1' ] && [ ! -e '$C/$L/.aitools/skills/d1' ]"
check "real harness: exit 0, OK row" "[ \"\$(rc)\" = 0 ] && nondetail | grep -E '^OK\|claude skills\|[0-9]+ added$' >/dev/null"
# No golden record: the tree is this checkout's own skills (it changes with every
# skill edit); the checks above run on every platform
rerun
check "real harness rerun: verified" "nondetail | grep -E '^OK\|claude skills\|[0-9]+ verified$' >/dev/null"

# Verify mirror/prune removes stale deployed aitool-continue and tool-adopt from ~/.claude/skills
seed_retired_batch3b() {
    manifest 'a|shared' 'aitool-continue|retired' 'tool-adopt|retired'
    hskill a SKILL.md 'skill a'
    hskill aitool-continue.bak.2026-10-25T000000Z SKILL.md 'retired ac'
    hskill tool-adopt.bak.2026-10-25T000000Z SKILL.md 'retired ta'
    dskill aitool-continue SKILL.md 'retired ac'
    dskill tool-adopt SKILL.md 'retired ta'
}
case_run retired-batch3b seed_retired_batch3b
check "retired batch3b: stale aitool-continue and tool-adopt pruned from ~/.claude/skills" \
    "[ \"\$(rc)\" = 0 ] && [ \"\$(status)\" = 'OK|claude skills|1 added, 2 removed' ] && [ ! -e '$(S)/aitool-continue' ] && [ ! -e '$(S)/tool-adopt' ] && row 'DETAIL|claude skills|removed: aitool-continue' && row 'DETAIL|claude skills|removed: tool-adopt'"

# ---------------------------------------------------------------------------
# Cursor (FO-5 + RFI e7bd-17): setup-user-cursor step 5 is presence-guarded on
# ~/.cursor and gated strictly to is_cursor_cloud (Linux only). On local
# macOS/Linux (and Windows), Cursor reads ~/.agents/skills so step 5 emits
# OK "cursor skills" "n/a (uses ~/.agents/skills)" and never writes ~/.cursor/skills.
# ---------------------------------------------------------------------------
cp "$ROOT/scripts/setup-user-cursor.sh" "$A/scripts/setup-user-cursor.sh"
cp "$ROOT/scripts/setup-user-cursor.ps1" "$A/scripts/setup-user-cursor.ps1"
CSTUB="$TMP_ROOT/cursor-stubs"
mkdir -p "$CSTUB"
printf '#!/usr/bin/env bash\necho "ripgrep 14.1.0"\n' > "$CSTUB/rg"
printf '#!/usr/bin/env bash\necho "2026.05.21-stub"\n' > "$CSTUB/agent"
chmod +x "$CSTUB/rg" "$CSTUB/agent"

CURSOR_TEST_ENV=""
CURSOR_TEST_PATH_PRE=""   # a stub directory put before $CSTUB (fault injection)
# run_cursor [FLAG]: setup-user-cursor under $C/$L, non-interactive
run_cursor() {
    local flag="${1:-}" p="$CSTUB:$PATH"
    if [ -n "$CURSOR_TEST_PATH_PRE" ]; then p="$CURSOR_TEST_PATH_PRE:$p"; fi
    if [ -n "$CURSOR_TEST_ENV" ]; then
        run_env "$C/$L" "$C/$L.summary" PATH="$p" AITOOLS_ENVIRONMENT="$CURSOR_TEST_ENV"
    else
        run_env "$C/$L" "$C/$L.summary" PATH="$p"
    fi
    script_cmd "$A/scripts" setup-user-cursor
    : > "$C/$L.summary"
    "${E[@]}" "${X[@]}" ${flag:+"$flag"} < /dev/null > "$C/$L.out" 2>&1
    echo $? > "$C/$L.rc"
}
# cursor_case NAME SEED_FN [FLAG]: as case_run, running setup-user-cursor
cursor_case() {
    C="$TMP_ROOT/$1"
    local seed="$2"
    mkdir -p "$C"
    H="$C/$L"
    seed_home "$H"
    "$seed"
    run_cursor "${3:-}"
}
cnondetail() { grep -F '|cursor skills|' "$C/${1:-$L}.summary" | grep -v '^DETAIL' | tail -n 1; }
cstatus() { grep '^OK|cursor skills|' "$C/${1:-$L}.summary" | tail -n 1; }   # status, for cursor skills
CS() { printf '%s' "$C/${1:-$L}/.cursor/skills"; }
crows() { grep -E '^(ACTION\||[A-Z]+\|cursor skills\|)' "$1" | LC_ALL=C sort; }
# cparity CASE: the ~/.cursor/skills record of the case (see golden_record)
cparity() { golden_record "$1" "$(CS)" crows; }
cskill() {  # cskill NAME REL TEXT: ~/.cursor/skills/NAME/REL (already there)
    mkdir -p "$(dirname "$H/.cursor/skills/$1/$2")"; printf '%s\n' "$3" > "$H/.cursor/skills/$1/$2"
}

seed_cursor_notinstalled() {
    manifest 's1|shared'
    hskill s1 SKILL.md '## shared s1'
}
CURSOR_TEST_ENV=""
cursor_case cursor-notinstalled seed_cursor_notinstalled
check "cursor notinstalled: exit 0, n/a (not installed), ~/.cursor not created" \
    "[ \"\$(rc)\" = 0 ] && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (not installed)' ] && [ ! -e '$C/$L/.cursor' ]"

seed_cursor_local() {
    mkdir -p "$H/.cursor"
    manifest 's1|shared'
    hskill s1 SKILL.md '## shared s1'
}
CURSOR_TEST_ENV=""
cursor_case cursor-local seed_cursor_local
check "cursor local: exit 0, OK n/a (uses ~/.agents/skills), ~/.cursor/skills not created" \
    "[ \"\$(rc)\" = 0 ] && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (uses ~/.agents/skills)' ] && [ ! -e '$(CS)' ]"

# Local prune (RFI d8de-3): on local machines step 5 backs up and removes the
# old aitools copies in ~/.cursor/skills (Cursor loads ~/.agents/skills too, so
# they are duplicates). A directory counts as an aitools copy only when its name
# (any case) is a harness skill or a retired one and every file in it (*.bak.*
# and OS junk ignored) equals the harness copy's file or one of its *.bak.*
# backups, or the whole directory matches a <name>.bak.* backup directory in
# ~/.aitools/skills. Everything else stays; a copy the user changed gets one
# WARN and one ACTION row. Backups go beside ~/.cursor/skills (newest 5 kept).
cbakdirs() { ls "$C/${1:-$L}/.cursor" | grep -c '^skills\.bak\.'; }   # backup dirs beside ~/.cursor/skills
cnewestbak() { ls -d "$C/$L/.cursor/"skills.bak.* | LC_ALL=C sort | tail -n 1; }
seed_cursor_prune() {
    mkdir -p "$H/.cursor"
    manifest 'cur|shared' 'edited|shared' 'gone|retired' 'stale|shared'
    hskill cur SKILL.md 'cur v2'; hskill cur refs/a.md 'ref a'
    hskill stale SKILL.md 'stale v2'; hskill stale SKILL.md.bak.2026-12-11T230208Z 'stale v1'
    hskill stale refs/b.md 'ref b'
    hskill edited SKILL.md 'edited v1'
    hskill gone.bak.2026-12-30T173012Z SKILL.md 'gone'                     # retired in the manifest
    hskill aitool-continue.bak.2026-12-30T173012Z SKILL.md 'ac'            # retired: only the backup dir is left
    hskill aitool-continue.bak.2026-12-30T173012Z refs/x.md 'ax'
    hskill tool-adopt.bak.2026-12-30T173012Z SKILL.md 'ta'
    cskill cur SKILL.md 'cur v2'; cskill cur refs/a.md 'ref a'             # identical copy
    cskill cur .DS_Store 'finder junk'                                     # OS junk never blocks it
    cskill Stale SKILL.md 'stale v1'; cskill Stale refs/b.md 'ref b'       # stale copy (a per-file backup), other case
    cskill aitool-continue SKILL.md 'ac'; cskill aitool-continue refs/x.md 'ax'
    cskill tool-adopt SKILL.md 'ta'
    cskill gone SKILL.md 'gone'
    cskill edited SKILL.md 'edited by me'                                  # a copy the user changed
    cskill mine SKILL.md 'my own'                                          # a user's own skill
    local i
    for i in 1 2 3 4 5; do cskill "../skills.bak.2026-01-0${i}T000000Z/old$i" SKILL.md "old backup $i"; done
}
CURSOR_TEST_ENV=""
cursor_case cursor-local-prune seed_cursor_prune
CKEPT_EDITED='WARN|cursor skills|Kept edited: an aitools skill name, but this directory matches no aitools copy (it may be your own) -- Cursor still loads it beside ~/.agents/skills; delete it if it is an old aitools copy'
check "cursor local prune: exit 0, OK n/a (uses ~/.agents/skills), one WARN record" \
    "[ \"\$(rc)\" = 0 ] && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (uses ~/.agents/skills)' ] && grep -qxF '$CKEPT_EDITED' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ] && [ \"\$(nrows ERROR 'cursor skills')\" = 0 ] && grep -q 'Pruning old aitools skill copies' '$C/$L.out'"
check "cursor local prune: identical, stale, retired and manifest-retired copies removed" \
    "[ ! -e '$(CS)/cur' ] && [ ! -e '$(CS)/Stale' ] && [ ! -e '$(CS)/aitool-continue' ] && [ ! -e '$(CS)/tool-adopt' ] && [ ! -e '$(CS)/gone' ]"
check "cursor local prune: one DETAIL row per removed copy" \
    "( for n in cur Stale aitool-continue tool-adopt gone; do grep -qxF \"DETAIL|cursor skills|removed: \$n\" '$C/$L.summary' || exit 1; done )"
check "cursor local prune: backups beside ~/.cursor/skills hold the removed copies (junk kept)" \
    "b=\$(cnewestbak) && grep -qx 'cur v2' \"\$b/cur/SKILL.md\" && [ -f \"\$b/cur/.DS_Store\" ] && grep -qx 'stale v1' \"\$b/Stale/SKILL.md\" && grep -qx ax \"\$b/aitool-continue/refs/x.md\" && grep -qx ta \"\$b/tool-adopt/SKILL.md\" && grep -qx gone \"\$b/gone/SKILL.md\""
check "cursor local prune: backups beside ~/.cursor/skills pruned to the newest 5" \
    "[ \"\$(cbakdirs)\" = 5 ] && [ ! -e '$C/$L/.cursor/skills.bak.2026-01-01T000000Z' ] && [ -d '$C/$L/.cursor/skills.bak.2026-01-02T000000Z' ]"
check "cursor local prune: the user's skill and the changed copy kept, ACTION row" \
    "grep -qx 'my own' '$(CS)/mine/SKILL.md' && grep -qx 'edited by me' '$(CS)/edited/SKILL.md' && grep -q 'Preserved user skill: mine' '$C/$L.out' && grep -qxF 'ACTION||Cursor still loads old skill copies in ~/.cursor/skills beside ~/.agents/skills: edited -- delete them unless you wrote them' '$C/$L.summary'"
check "cursor local prune: ~/.aitools/skills untouched" \
    "grep -qx 'stale v1' '$C/$L/.aitools/skills/stale/SKILL.md.bak.2026-12-11T230208Z' && grep -qx ac '$C/$L/.aitools/skills/aitool-continue.bak.2026-12-30T173012Z/SKILL.md'"
cparity cursor-local-prune
run_cursor
check "cursor local prune rerun: nothing removed, the changed copy one WARN record again" \
    "[ \"\$(rc)\" = 0 ] && ! grep -qF 'DETAIL|cursor skills|removed:' '$C/$L.summary' && grep -qxF '$CKEPT_EDITED' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ] && [ \"\$(cbakdirs)\" = 5 ]"
cparity cursor-local-prune-rerun

cursor_case cursor-local-prune-dry seed_cursor_prune --dry-run
check "cursor local prune dry run: nothing removed or backed up, removal previewed" \
    "[ \"\$(rc)\" = 0 ] && [ -d '$(CS)/cur' ] && [ -d '$(CS)/aitool-continue' ] && [ \"\$(cbakdirs)\" = 5 ] && [ -d '$C/$L/.cursor/skills.bak.2026-01-01T000000Z' ] && grep -q 'DRY RUN\] Would back up and remove cur' '$C/$L.out' && grep -qxF '$CKEPT_EDITED' '$C/$L.summary'"
cparity cursor-local-prune-dry

# No ~/.aitools/skills (deploy-harness has not run): nothing can be proven an
# aitools copy, so nothing is removed (info log only)
seed_cursor_prune_noharness() {
    mkdir -p "$H/.cursor"
    cskill cur SKILL.md 'cur v2'
    cskill aitool-continue SKILL.md 'ac'
}
cursor_case cursor-local-prune-noharness seed_cursor_prune_noharness
check "cursor local prune, no harness skills: nothing removed, logged, no WARN" \
    "[ \"\$(rc)\" = 0 ] && [ -d '$(CS)/cur' ] && [ -d '$(CS)/aitool-continue' ] && [ \"\$(cbakdirs)\" = 0 ] && grep -q 'old aitools copies in .* cannot be recognised; none removed' '$C/$L.out' && [ \"\$(nrows WARN 'cursor skills')\" = 0 ] && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (uses ~/.agents/skills)' ]"
cparity cursor-local-prune-noharness

# Symlinks (macOS/Linux only: no golden record, Windows cannot build them): a
# symlink at ~/.cursor/skills/<name> is never followed or removed, also at an
# aitools name; a symlink inside a copy makes it not an aitools copy
seed_cursor_prune_links() {
    mkdir -p "$H/.cursor"
    manifest 'cur|shared' 'lnk|shared'
    hskill cur SKILL.md 'cur v2'; hskill cur refs/a.md 'ref a'
    hskill lnk SKILL.md 'lnk'
    cskill cur SKILL.md 'cur v2'; ln -s ../../../.aitools/skills/cur/refs/a.md "$H/.cursor/skills/cur/a-link.md"
    mkdir -p "$H/.agents/skills/firecrawl" "$H/.agents/skills/lnk"
    printf 'fc\n' > "$H/.agents/skills/firecrawl/SKILL.md"; printf 'lnk\n' > "$H/.agents/skills/lnk/SKILL.md"
    ln -s ../../.agents/skills/firecrawl "$H/.cursor/skills/firecrawl"
    ln -s ../../.agents/skills/lnk "$H/.cursor/skills/lnk"
}
cursor_case cursor-local-prune-links seed_cursor_prune_links
check "cursor local prune, symlinks: top-level symlinks kept and never followed" \
    "[ \"\$(rc)\" = 0 ] && [ -L '$(CS)/firecrawl' ] && [ -L '$(CS)/lnk' ] && grep -qx fc '$C/$L/.agents/skills/firecrawl/SKILL.md' && grep -qx lnk '$C/$L/.agents/skills/lnk/SKILL.md' && grep -q 'Preserved lnk: a symlink (never followed)' '$C/$L.out'"
check "cursor local prune, symlinks: a copy holding a symlink kept, one WARN record" \
    "[ -L '$(CS)/cur/a-link.md' ] && grep -qx 'cur v2' '$(CS)/cur/SKILL.md' && grep -qF 'WARN|cursor skills|Kept cur:' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ] && ! grep -qF 'DETAIL|cursor skills|removed:' '$C/$L.summary'"

# PR #291 review N1: a copy at a retired name (only <name>.bak.* in
# ~/.aitools/skills) holding a directory symlink (a junction in the .ps1
# harness) is not an aitools copy: WARN and ACTION, no ERROR, no backup dir.
# Golden record shared with the .ps1 harness (symlinks are not listed).
CKEPT_OLD='WARN|cursor skills|Kept old: an aitools skill name, but this directory matches no aitools copy (it may be your own) -- Cursor still loads it beside ~/.agents/skills; delete it if it is an old aitools copy'
seed_cursor_prune_retired_link() {
    mkdir -p "$H/.cursor"
    manifest 'old|retired'
    hskill old.bak.2026-12-30T173012Z SKILL.md 'old'; hskill old.bak.2026-12-30T173012Z refs/r.md 'ref'
    cskill old SKILL.md 'old'
    mkdir -p "$H/elsewhere/refs"; printf 'ref\n' > "$H/elsewhere/refs/r.md"
    ln -s ../../../elsewhere/refs "$H/.cursor/skills/old/refs"
}
cursor_case cursor-local-prune-retired-link seed_cursor_prune_retired_link
check "cursor local prune, retired copy holding a symlink: kept, one WARN, ACTION, no ERROR, no backup dir" \
    "[ \"\$(rc)\" = 0 ] && grep -qxF '$CKEPT_OLD' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ] && [ \"\$(nrows ERROR 'cursor skills')\" = 0 ] && grep -qxF 'ACTION||Cursor still loads old skill copies in ~/.cursor/skills beside ~/.agents/skills: old -- delete them unless you wrote them' '$C/$L.summary' && [ \"\$(cbakdirs)\" = 0 ] && [ -L '$(CS)/old/refs' ] && grep -qx ref '$C/$L/elsewhere/refs/r.md'"
cparity cursor-local-prune-retired-link

# A copy holding a read-only file (chmod 444 here; the ReadOnly attribute in the
# .ps1 harness, PR #291 review N9; RFI d8de-24): removed after its verified
# backup, and an old backup holding a read-only file is rotated out; no WARN,
# no ERROR. Golden record shared with the .ps1 harness.
seed_cursor_prune_readonly() {
    mkdir -p "$H/.cursor"
    manifest 'cur|shared'
    hskill cur SKILL.md 'cur v2'; hskill cur ro.md 'read-only'
    cskill cur SKILL.md 'cur v2'; cskill cur ro.md 'read-only'
    chmod 444 "$H/.cursor/skills/cur/ro.md"
    local i
    for i in 1 2 3 4 5; do cskill "../skills.bak.2026-01-0${i}T000000Z/old$i" SKILL.md "old backup $i"; done
    chmod 444 "$H/.cursor/skills.bak.2026-01-01T000000Z/old1/SKILL.md"
}
cursor_case cursor-local-prune-readonly seed_cursor_prune_readonly
check "cursor local prune, a copy holding a read-only file: removed, no WARN, no ERROR" \
    "[ \"\$(rc)\" = 0 ] && [ ! -e '$(CS)/cur' ] && grep -qxF 'DETAIL|cursor skills|removed: cur' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 0 ] && [ \"\$(nrows ERROR 'cursor skills')\" = 0 ]"
check "cursor local prune, a copy holding a read-only file: the backup holds it; the old backup holding one rotated out (newest 5 kept)" \
    "b=\$(cnewestbak) && grep -qx 'read-only' \"\$b/cur/ro.md\" && [ \"\$(cbakdirs)\" = 5 ] && [ ! -e '$C/$L/.cursor/skills.bak.2026-01-01T000000Z' ] && [ -d '$C/$L/.cursor/skills.bak.2026-01-02T000000Z' ] && ! grep -q 'Could not prune' '$C/$L.out'"
cparity cursor-local-prune-readonly

# PR #291 review N4(b): a name retired only in the manifest (no harness dir, no
# backup dir): nothing can prove the copy, so it is kept with WARN and ACTION
seed_cursor_prune_manifest_only() {
    mkdir -p "$H/.cursor"
    manifest 'gone2|retired'
    cskill gone2 SKILL.md 'gone2'
}
cursor_case cursor-local-prune-manifest-only seed_cursor_prune_manifest_only
check "cursor local prune, retired only in the manifest: kept, one WARN, ACTION, no backup dir" \
    "[ \"\$(rc)\" = 0 ] && grep -qx gone2 '$(CS)/gone2/SKILL.md' && grep -qF 'WARN|cursor skills|Kept gone2:' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ] && grep -qxF 'ACTION||Cursor still loads old skill copies in ~/.cursor/skills beside ~/.agents/skills: gone2 -- delete them unless you wrote them' '$C/$L.summary' && [ \"\$(cbakdirs)\" = 0 ]"
cparity cursor-local-prune-manifest-only

# PR #291 review N4(a): ~/.cursor/skills itself a symlink: never followed,
# nothing pruned, nothing backed up
seed_cursor_prune_dest_link() {
    mkdir -p "$H/.cursor" "$H/elsewhere-skills/cur"
    manifest 'cur|shared'
    hskill cur SKILL.md 'cur v2'
    printf 'cur v2\n' > "$H/elsewhere-skills/cur/SKILL.md"
    ln -s ../elsewhere-skills "$H/.cursor/skills"
}
cursor_case cursor-local-prune-dest-link seed_cursor_prune_dest_link
check "cursor local prune, ~/.cursor/skills a symlink: nothing pruned, logged, no backup dir" \
    "[ \"\$(rc)\" = 0 ] && [ -L '$(CS)' ] && grep -qx 'cur v2' '$C/$L/elsewhere-skills/cur/SKILL.md' && grep -q 'is a symlink -- never followed; nothing pruned' '$C/$L.out' && [ \"\$(cbakdirs)\" = 0 ] && ! grep -qF 'DETAIL|cursor skills|' '$C/$L.summary' && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (uses ~/.agents/skills)' ]"

# PR #291 review N3: the backup of a copy fails (a cp stub fails every copy
# into skills.bak.*): the copy stays, one ERROR, no old backup rotated out and
# no empty backup dir left
CBAKFAIL_STUB="$TMP_ROOT/cp-bakfail-stub"
mkdir -p "$CBAKFAIL_STUB"
printf '%s\n' '#!/usr/bin/env bash' \
    'for a in "$@"; do case "$a" in *skills.bak.*) printf "cp: %s: injected failure\n" "$a" >&2; exit 1 ;; esac; done' \
    'exec /bin/cp "$@"' > "$CBAKFAIL_STUB/cp"
chmod +x "$CBAKFAIL_STUB/cp"
seed_cursor_prune_bakfail() {
    mkdir -p "$H/.cursor"
    manifest 'cur|shared'
    hskill cur SKILL.md 'cur v2'
    cskill cur SKILL.md 'cur v2'
    local i
    for i in 1 2 3 4 5; do cskill "../skills.bak.2026-01-0${i}T000000Z/old$i" SKILL.md "old backup $i"; done
}
CURSOR_TEST_PATH_PRE="$CBAKFAIL_STUB"
cursor_case cursor-local-prune-bakfail seed_cursor_prune_bakfail
CURSOR_TEST_PATH_PRE=""
check "cursor local prune, backup fails: exit 1, copy kept, one ERROR, a failed DETAIL row" \
    "[ \"\$(rc)\" = 1 ] && grep -qx 'cur v2' '$(CS)/cur/SKILL.md' && [ \"\$(nrows ERROR 'cursor skills')\" = 1 ] && grep -qF 'ERROR|cursor skills|Not removed: cur (old aitools copy)|' '$C/$L.summary' && grep -qxF 'DETAIL|cursor skills|failed: cur' '$C/$L.summary'"
check "cursor local prune, backup fails: no old backup rotated out, no new backup dir left" \
    "[ \"\$(cbakdirs)\" = 5 ] && [ -d '$C/$L/.cursor/skills.bak.2026-01-01T000000Z' ] && [ -z \"\$(ls '$C/$L/.cursor' | grep '^skills\\.bak\\.' | grep -v '^skills\\.bak\\.2026-01-0[1-5]T000000Z\$')\" ] && ! grep -q 'Pruned old backup' '$C/$L.out'"

if [ "$TEST_PLATFORM" = "linux" ]; then
    CURSOR_TEST_ENV="cursor-cloud"
    seed_cursor() {
        mkdir -p "$H/.cursor"
        manifest 'd1|dotprofile' 'gone|retired' 'mine2|retired' 'p1|aitools' 's1|shared'
        hskill s1 SKILL.md '## shared s1'
        hskill s1 scripts/run.sh '#!/bin/sh'; chmod 755 "$H/.aitools/skills/s1/scripts/run.sh"
        hskill p1 SKILL.md '## project p1'
        hskill d1 SKILL.md '## dot d1'
        hskill gone.bak.2026-10-25T000000Z SKILL.md 'gone'
        cskill gone SKILL.md 'gone'                      # the fan-out's copy of a retired skill
        cskill mine2 SKILL.md 'my own'                   # a user's skill at a retired name
        cskill mine SKILL.md 'mine'                      # a user's own skill
        mkdir -p "$H/.agents/skills/firecrawl"; printf 'fc\n' > "$H/.agents/skills/firecrawl/SKILL.md"
        ln -s ../../.agents/skills/firecrawl "$H/.cursor/skills/firecrawl"
    }
    cursor_case cursor seed_cursor
    CKEPT_MINE2='WARN|cursor skills|Kept mine2: the skills manifest retires mine2, but this directory matches no harness copy (it may be your own) -- Cursor still loads it; delete it if it is an old fan-out copy'
    check "cursor (cursor-cloud): exit 0, OK status 4 added, 1 removed; the kept dir is one WARN record" "[ \"\$(rc)\" = 0 ] && [ \"\$(cstatus)\" = 'OK|cursor skills|4 added, 1 removed' ] && grep -qxF '$CKEPT_MINE2' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ]"
    check "cursor (cursor-cloud): shared, aitools, dotprofile skills in ~/.cursor/skills, x bit kept" "grep -qx '## shared s1' '$(CS)/s1/SKILL.md' && grep -qx '## project p1' '$(CS)/p1/SKILL.md' && grep -qx '## dot d1' '$(CS)/d1/SKILL.md' && [ -x '$(CS)/s1/scripts/run.sh' ]"
    check "cursor (cursor-cloud): nothing written to ~/.claude/skills" "[ ! -e '$C/$L/.claude/skills' ]"
    for lang in $L; do
        check "cursor $lang (cursor-cloud): adopt=none for every source" "logged 'cursor skills: s1/SKILL.md source=shared adopt=none' $lang && logged 'cursor skills: p1/SKILL.md source=aitools adopt=none' $lang && logged 'cursor skills: d1/SKILL.md source=dotprofile adopt=none' $lang"
    done
    check "cursor (cursor-cloud): retired copy removed, backed up beside ~/.cursor/skills" "[ ! -e '$(CS)/gone' ] && b=\$(ls -d '$C/$L/.cursor/'skills.bak.* | sed -n '1p') && grep -qx gone \"\$b/gone/SKILL.md\" && grep -qxF 'DETAIL|cursor skills|removed: gone' '$C/$L.summary'"
    check "cursor (cursor-cloud): user skill at a retired name kept, ACTION row" "grep -qx 'my own' '$(CS)/mine2/SKILL.md' && grep -qxF 'ACTION||Cursor still loads retired skills in ~/.cursor/skills: mine2 -- delete them unless you wrote them' '$C/$L.summary'"
    check "cursor (cursor-cloud): a user's own skill kept" "grep -qx mine '$(CS)/mine/SKILL.md' && grep -q 'Preserved unmanaged skill: mine' '$C/$L.out'"
    check "cursor (cursor-cloud): firecrawl symlink preserved, never followed" "[ -L '$(CS)/firecrawl' ] && [ \"\$(readlink '$(CS)/firecrawl')\" = ../../.agents/skills/firecrawl ] && [ \"\$(ls '$C/$L/.agents/skills/firecrawl')\" = SKILL.md ]"
    check "cursor (cursor-cloud): step 5 logged after step 4" "grep -q 'Step 5: Cursor user skills' '$C/$L.out'"
    check "cursor (cursor-cloud): the fan-out deploys; the local prune does not run" "! grep -q 'Pruning old aitools skill copies' '$C/$L.out' && grep -qx mine '$(CS)/mine/SKILL.md'"
    cparity cursor
    run_cursor
    check "cursor rerun (cursor-cloud): OK status 4 verified; the kept dir is one WARN record" "[ \"\$(cstatus)\" = 'OK|cursor skills|4 verified' ] && grep -qxF '$CKEPT_MINE2' '$C/$L.summary' && [ \"\$(nrows WARN 'cursor skills')\" = 1 ]"
    cparity cursor-rerun

    seed_cursor_none() { cskill mine SKILL.md 'mine'; }
    cursor_case cursor-none seed_cursor_none
    check "cursor (cursor-cloud), no harness skills: no cursor skills row, logged, ~/.cursor/skills untouched" "[ \"\$(rc)\" = 0 ] && [ -z \"\$(cnondetail)\" ] && ! grep -qF '|cursor skills|' '$C/$L.summary' && grep -q 'No harness skills at .*setup-user-skills deploys skills' '$C/$L.out' && [ \"\$(ls '$(CS)')\" = mine ]"
    cparity cursor-none

    seed_cursor_retired_only() {
        mkdir -p "$H/.cursor"
        manifest 'gone|retired'
        mkdir -p "$H/.aitools/rules"
        printf '# aitools rules manifest v1\nx.md\tretired\n' > "$H/.aitools/rules/.aitools-rules-manifest"
    }
    cursor_case cursor-retired-only seed_cursor_retired_only
    check "cursor (cursor-cloud), only retired names: both steps write n/a (nothing to deploy)" "[ \"\$(rc)\" = 0 ] && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (nothing to deploy)' ] && [ \"\$(grep -F '|cursor rules|' '$C/$L.summary' | grep -v '^DETAIL' | tail -n 1)\" = 'OK|cursor rules|n/a (nothing to deploy)' ]"
    cparity cursor-retired-only
else
    CURSOR_TEST_ENV="cursor-cloud"
    cursor_case cursor-cloud-clamp seed_cursor_local
    check "cursor off-linux clamp: AITOOLS_ENVIRONMENT=cursor-cloud clamps to local (n/a uses ~/.agents/skills)" \
        "[ \"\$(rc)\" = 0 ] && [ \"\$(cnondetail)\" = 'OK|cursor skills|n/a (uses ~/.agents/skills)' ] && [ ! -e '$(CS)' ]"
    skip "cursor-cloud fan-out cases (Linux only; AITOOLS_ENVIRONMENT clamps to local on $TEST_PLATFORM)"
fi

printf '\n%d passed, %d failed, %d skipped (%s: %s scripts)\n' "$PASS" "$FAIL" "$SKIP" "$TEST_PLATFORM" sh
[ "$FAIL" -eq 0 ]
