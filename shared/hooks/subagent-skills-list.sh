#!/usr/bin/env bash
# subagent-skills-list.sh -- SubagentStart and PostToolUse hook: inject the skills list
#
# Intent: **Purpose**: Give every subagent the list of skills it can load: each
# skill's name, description and SKILL.md location, gathered at run time by
# iterating the project, user and harness skill directories, so a delegate
# knows which skills exist without its delegation prompt listing them
# (commander GB-5, plans/grok-build-context-management.md). Claude Code gets
# it when the subagent starts (SubagentStart); Grok Build, whose SubagentStart
# output reaches no model, gets it with the result of the subagent's first
# tool call (PostToolUse). **Scope**: Scanning the skill directories, reading
# each SKILL.md frontmatter, formatting the list within the context budget, the
# fallback text when the list cannot be built, and the once-per-subagent
# marker of the PostToolUse channel. NOT which skills a delegate must load (the
# delegation prompt, /delegate skill). NOT plugin skills. NOT the rule text
# that tells agents what to do when nothing was injected (user rule
# delegation.md, D-DEL15, "Skills list for delegates"). **Audience**: Every
# subagent in Claude Code and Grok Build (reads the injected text); agents
# maintaining the harness hooks; the tests in
# tests/hooks/test-subagent-skills-list.sh.
#
# Hook contract:
#   - Registered twice in the manifest, matcher "" both times: SubagentStart
#     (every agent type) and PostToolUse (every tool). It dispatches on the
#     payload's "hook_event_name": SubagentStart, or no event name at all
#     (empty or malformed input) -> the list; PostToolUse -> the Grok Build
#     channel below; any other event -> exit 0, no output
#   - stdin: the hook payload JSON; read are "hook_event_name", "cwd" (to find
#     the project; else the process directory) and, on PostToolUse,
#     "subagentType" and "sessionId" / "session_id"
#   - stdout: one line, {"hookSpecificOutput":{"hookEventName":"SubagentStart"
#     or "PostToolUse","additionalContext":"<text>"}}, or nothing; stderr:
#     nothing, unless something failed (then one diagnostic line)
#   - Exit 0 always, also on an internal error (an EXIT trap prints the
#     fallback text, or on the PostToolUse fast path one stderr line). No mode
#     variable: it never blocks, so the observe / enforce rollout
#     (.claude/rules/hook-rollout.md) does not apply
#
# Grok Build channel (PostToolUse). Measured with grok 2.0.15 (daemon route)
# and Claude Code 2.1.339, in aitools
# .aitools/channel/handoffs/2026-12-10_91343f5b-missions/baf2-6-hooks/:
# b2eb-1-gbprobe-report.md sections (b), (c), (g) and b2eb-2-ccprobe-report.md
# section (a). In Grok Build, SubagentStart output reaches no model, while
# PostToolUse hookSpecificOutput.additionalContext reaches a subagent with the
# result of its tool call; every event inside a Grok child carries a
# top-level "subagentType" and the child's own "sessionId". Claude Code
# delivers SubagentStart context, and its payloads carry no "subagentType" (a
# subagent's tool events have agent_id / agent_type), so on Claude Code the
# PostToolUse entry always takes the fast path and prints nothing.
#   - Fast path, on every tool call in both harnesses, bash builtins only (no
#     external command; stdin is read with $(< /dev/stdin): no fork in bash
#     5.2, one subshell and no exec in bash 3.2): no "subagentType" key ->
#     exit 0, no output; no child id ("sessionId", else "session_id", else
#     $GROK_SESSION_ID) -> exit 0, no output (nothing to key the marker on);
#     the child's marker exists -> exit 0, no output. A "subagentType" key
#     inside a nested object counts too (in a string value the quotes are
#     escaped and never match); the cost is at most one list in that session
#   - First tool call of a child: the marker is created (with noclobber, so of
#     two parallel first calls only one prints), then the list is printed as
#     for SubagentStart, with hookEventName "PostToolUse" and a header saying
#     it was gathered at the first tool call. A marker that cannot be created
#     is reported on stderr in one line and the list is still printed (and
#     again at the next tool call). A child that makes no tool call gets no
#     list; the rule's fallback covers it
#   - Marker: ${TMPDIR:-/tmp}/aitools-hooks-${USER:-user}/skills-list/<child id>,
#     an empty file; the id and the user name are reduced to [A-Za-z0-9._-],
#     and an id of "." or ".." counts as no id. Lifetime: each time this hook
#     creates a marker it removes the markers in that directory older than 7
#     days; the OS temp cleanup may remove them sooner (a child then gets the
#     list once more)
#
# Skill directories, in precedence order (the first copy of a skill name is
# listed, later copies are counted only; directories that do not exist are
# skipped):
#   1. project: <repo>/.claude/skills, <repo>/.grok/skills, <repo>/.cursor/skills,
#      <repo> = $CLAUDE_PROJECT_DIR when it is a directory, else the git
#      toplevel of the payload cwd, else the payload cwd
#   2. claude user:      $HOME/.claude/skills
#   3. aitools harness:  $HOME/.aitools/skills
#   4. cursor user:      $HOME/.cursor/skills
#   5. grok user:        ${GROK_HOME:-$HOME/.grok}/skills
#   6. grok bundled:     ${GROK_HOME:-$HOME/.grok}/bundled/skills
# A skill is a directory with a regular file SKILL.md. A directory without one
# is searched up to two levels deeper (covers ~/.claude/skills/synced/<id>/<name>).
# Names starting with "." or containing ".bak." are skipped at every level. In
# 2-4, names that $HOME/.aitools/skills/.aitools-skills-manifest marks
# "retired" are skipped; never in the project directories.
#
# Budget: the text is at most 9,000 characters (Claude Code and Grok Build clip
# additionalContext at 10,000). Descriptions are cut to 160 characters; while
# over budget, 10 characters shorter at a time down to 60, then left out; then
# skills are dropped from the lowest-precedence directory up, and a closing
# line says how many. Every description gets the same cut.
#
# Telemetry: one hook_fire event (src "ssl", "event" SubagentStart or
# PostToolUse) appended to <session dir>/events.jsonl when
# <git toplevel>/.scratch/.current-session exists; best effort. None on the
# fast path.
#
# Performance: one perl process scans, parses, formats and JSON-escapes
# (PERLIO=:perlio: no CRLF layer under Strawberry Perl). The fast path costs
# a bash start: builtin read was not used because it reads a pipe one byte at
# a time (about 300 ms for a 1 MB payload, macOS arm64, 2026-12-10).
# Platform: macOS + Linux + Windows Git Bash (bash 3.2 compatible). On Windows
# the directory paths are printed in mixed form (C:/...) through cygpath -m, so
# a Read tool can open them.

set -euo pipefail

_SSL_DONE=0
_SSL_EVENT="SubagentStart"                 # the event the output is for
_SSL_WHEN="when this subagent started"     # when the list was gathered, in the text
_SSL_QUIET=0          # 1 on the PostToolUse fast path: an internal error prints nothing on stdout
_SSL_ROOTS=""         # one "label<TAB>check-retired<TAB>path" line per existing directory
_SSL_SESSION_DIR=""

# json_escape <text>: escape for a JSON string value (bash 3.2: no ${x@Q})
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

# fallback <reason>: print the fallback context naming the directories that exist
fallback() {
    local reason="$1" dirs="" line path text
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        path="${line#*	}"
        path="${path#*	}"
        if [ -z "$dirs" ]; then dirs="$path"; else dirs="$dirs, $path"; fi
    done <<EOF
$_SSL_ROOTS
EOF
    [ -n "$dirs" ] || dirs="none"
    text="[skills-list] The aitools hook subagent-skills-list.sh could not build the skills list $_SSL_WHEN ($reason; user rule delegation.md, D-DEL15). Gather it yourself: list the SKILL.md files under the skill directories below (each skill is <directory>/<name>/SKILL.md, some one or two levels deeper), read the name and description in each file's frontmatter, and Read the SKILL.md of every skill your task needs. Skill directories that exist: $dirs."
    printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}}\n' "$_SSL_EVENT" "$(json_escape "$text")"
    printf 'subagent-skills-list: %s\n' "$reason" >&2
    if [ -n "$_SSL_SESSION_DIR" ]; then
        # 2>/dev/null || true: best effort telemetry, deliberately unchecked; the
        # context is already on stdout and a failed append must not fail the hook
        printf '{"t":"%s","type":"hook_fire","src":"ssl","event":"%s","d":{"skills":0,"total":0,"chars":%d,"truncated":0,"fallback":1}}\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$_SSL_EVENT" "${#text}" >> "$_SSL_SESSION_DIR/events.jsonl" 2>/dev/null || true
    fi
}

_ssl_on_exit() {
    set +e
    if [ "$_SSL_DONE" != 1 ]; then
        _SSL_DONE=1
        if [ "$_SSL_QUIET" = 1 ]; then
            printf 'subagent-skills-list: stopped on an internal error on the PostToolUse fast path (no output)\n' >&2
        else
            fallback "the hook stopped on an internal error"
        fi
    fi
    exit 0
}
trap _ssl_on_exit EXIT

# _ssl_quiet_exit: end with no output (the EXIT trap then prints nothing)
_ssl_quiet_exit() {
    _SSL_DONE=1
    exit 0
}

# $(< file) is bash's own read: no external command, and no fork in bash 5.2.
# Not the read builtin: it takes one system call per byte from a pipe.
INPUT=$(< /dev/stdin)

# --- Event dispatch. Only an unescaped key matches: in a JSON string value the
# quotes are escaped. No event name (empty or malformed input): SubagentStart.
case "$INPUT" in
    *'"hook_event_name":"PostToolUse"'*|*'"hook_event_name": "PostToolUse"'*)
        _SSL_EVENT="PostToolUse"
        _SSL_WHEN="at this subagent's first tool call"
        _SSL_QUIET=1
        ;;
    *'"hook_event_name":"SubagentStart"'*|*'"hook_event_name": "SubagentStart"'*) ;;
    *'"hook_event_name"'[:[:space:]]*) _ssl_quiet_exit ;;
esac

# --- Grok Build channel (header comment): once per child, at its first tool call
if [ "$_SSL_EVENT" = "PostToolUse" ]; then
    case "$INPUT" in
        *'"subagentType"'*) ;;
        *) _ssl_quiet_exit ;;   # not a Grok Build child (every Claude Code payload)
    esac
    _st_re='"subagentType"[[:space:]]*:[[:space:]]*"([^"]+)"'
    [[ $INPUT =~ $_st_re ]] || _ssl_quiet_exit
    _id=""
    _id_re='"sessionId"[[:space:]]*:[[:space:]]*"([^"]*)"'
    if [[ $INPUT =~ $_id_re ]]; then
        _id="${BASH_REMATCH[1]}"
    fi
    if [ -z "$_id" ]; then
        _id_re='"session_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
        if [[ $INPUT =~ $_id_re ]]; then
            _id="${BASH_REMATCH[1]}"
        fi
    fi
    if [ -z "$_id" ]; then
        _id="${GROK_SESSION_ID:-}"
    fi
    _id="${_id//[!A-Za-z0-9._-]/_}"
    case "$_id" in
        ""|.|..) _ssl_quiet_exit ;;   # no usable id: nothing to key the marker on
    esac
    _user="${USER:-${USERNAME:-${LOGNAME:-user}}}"
    _user="${_user//[!A-Za-z0-9._-]/_}"
    case "$_user" in
        ""|.|..) _user="user" ;;
    esac
    _tmp="${TMPDIR:-/tmp}"
    _MARK_PARENT="${_tmp%/}/aitools-hooks-$_user"
    _MARK_DIR="$_MARK_PARENT/skills-list"
    _MARK="$_MARK_DIR/$_id"
    if [ -d "$_MARK_PARENT" ] && [ ! -L "$_MARK_PARENT" ] && [ -O "$_MARK_PARENT" ] \
        && [ -d "$_MARK_DIR" ] && [ ! -L "$_MARK_DIR" ] && [ -O "$_MARK_DIR" ] \
        && [ -f "$_MARK" ] && [ ! -L "$_MARK" ]; then
        _ssl_quiet_exit   # this child already has the list
    fi

    # First tool call of this child: from here on a failure prints the fallback
    _SSL_QUIET=0
    _out=""
    _tmp_base="${_tmp%/}"
    if [ -n "$_tmp_base" ] && [ ! -e "$_tmp_base" ] && [ ! -L "$_tmp_base" ]; then
        if ! _out=$(mkdir -p "$_tmp_base" 2>&1) && [ ! -d "$_tmp_base" ]; then
            printf 'subagent-skills-list: cannot create the temporary directory %s (%s); the list is printed again at the next tool call\n' \
                "$_tmp_base" "${_out//$'\n'/ }" >&2
        fi
    fi
    _dir_ok=1
    for _d in "$_MARK_PARENT" "$_MARK_DIR"; do
        if [ -L "$_d" ]; then
            printf 'subagent-skills-list: refusing unsafe marker directory %s (symlink or not owned by current user); the list is printed again at the next tool call\n' \
                "$_d" >&2
            _dir_ok=0
            break
        fi
        if [ ! -d "$_d" ] && ! _out=$(mkdir -m 0700 "$_d" 2>&1) && [ ! -d "$_d" ]; then
            printf 'subagent-skills-list: cannot create the marker directory %s (%s); the list is printed again at the next tool call\n' \
                "$_d" "${_out//$'\n'/ }" >&2
            _dir_ok=0
            break
        fi
        if [ -L "$_d" ] || [ ! -O "$_d" ]; then
            printf 'subagent-skills-list: refusing unsafe marker directory %s (symlink or not owned by current user); the list is printed again at the next tool call\n' \
                "$_d" >&2
            _dir_ok=0
            break
        fi
    done
    if [ "$_dir_ok" = 1 ]; then
        if _out=$(set -C; { : > "$_MARK"; } 2>&1); then
            # Best effort: remove this directory's markers older than 7 days (10080
            # minutes) so it does not grow without bound; a failure is reported on
            # stderr and changes nothing else
            if ! _out=$(find "$_MARK_DIR" -mindepth 1 -maxdepth 1 -type f -mmin +10080 -delete 2>&1); then
                printf 'subagent-skills-list: removing markers older than 7 days in %s failed: %s\n' \
                    "$_MARK_DIR" "${_out//$'\n'/ }" >&2
            fi
        elif [ -f "$_MARK" ] && [ ! -L "$_MARK" ]; then
            _ssl_quiet_exit   # a parallel first tool call of this child created it first
        else
            printf 'subagent-skills-list: cannot create the marker %s (%s); the list is printed again at the next tool call\n' \
                "$_MARK" "${_out//$'\n'/ }" >&2
        fi
    fi
fi

# --- Project directory: payload cwd (JSON-unescaped), else the process directory
CWD=""
_cwd_re='"cwd"[[:space:]]*:[[:space:]]*"([^"]*)"'
# JSON \\ and \/ undone with a quoted pattern and an unquoted replacement
# variable: the one form that gives the same result in bash 3.2 and 5
_bs='\'
_bs2='\\'
_bsl='\/'
_sl='/'
if [[ $INPUT =~ $_cwd_re ]]; then
    CWD="${BASH_REMATCH[1]}"
    CWD="${CWD//"$_bs2"/$_bs}"
    CWD="${CWD//"$_bsl"/$_sl}"
fi
if [ -z "$CWD" ] || [ ! -d "$CWD" ]; then
    CWD="$PWD"
fi

GIT_TOP=""
if command -v git >/dev/null 2>&1; then
    # 2>/dev/null: outside a git repo rev-parse fails by design; checked: empty GIT_TOP
    if GIT_TOP=$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null); then
        :
    else
        GIT_TOP=""
    fi
fi
if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
    PROJECT="$CLAUDE_PROJECT_DIR"
elif [ -n "$GIT_TOP" ]; then
    PROJECT="$GIT_TOP"
else
    PROJECT="$CWD"
fi

# --- Telemetry session dir (best effort)
if [ -n "$GIT_TOP" ] && [ -f "$GIT_TOP/.scratch/.current-session" ]; then
    # 2>/dev/null: an unreadable pointer only disables telemetry; checked: -d below
    if _sd=$(cat "$GIT_TOP/.scratch/.current-session" 2>/dev/null); then
        _sd="${_sd%%$'\n'*}"
        _sd="${_sd//$'\r'/}"
        if [ -d "$_sd" ]; then
            _SSL_SESSION_DIR="$_sd"
        fi
    fi
fi

# --- Home directories, in mixed form on Windows Git Bash
H="${HOME:-}"
G="${GROK_HOME:-${H:+$H/.grok}}"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        if command -v cygpath >/dev/null 2>&1; then
            # 2>/dev/null: a cygpath failure keeps the paths as they are; checked: four non-empty lines
            if _conv=$(cygpath -m "${H:-/}" "${G:-/}" "$PROJECT" "${_SSL_SESSION_DIR:-/}" 2>/dev/null); then
                _h="${_conv%%$'\n'*}"
                _r1="${_conv#*$'\n'}"
                _g="${_r1%%$'\n'*}"
                _r2="${_r1#*$'\n'}"
                _p="${_r2%%$'\n'*}"
                _s="${_r2#*$'\n'}"
                if [ -n "$_h" ] && [ -n "$_g" ] && [ -n "$_p" ] && [ -n "$_s" ] && [ "$_r2" != "$_r1" ] && [ "$_s" != "$_r2" ]; then
                    if [ -n "$H" ]; then H="$_h"; fi
                    if [ -n "$G" ]; then G="$_g"; fi
                    PROJECT="$_p"
                    if [ -n "$_SSL_SESSION_DIR" ]; then _SSL_SESSION_DIR="$_s"; fi
                fi
            fi
        fi
        ;;
esac
[ "$H" = "/" ] || H="${H%/}"
[ "$G" = "/" ] || G="${G%/}"
[ "$PROJECT" = "/" ] || PROJECT="${PROJECT%/}"

# add_root <label> <check-retired 0|1> <path>: keep it when it exists and is new
add_root() {
    [ -d "$3" ] || return 0
    case "$_SSL_ROOTS" in *"	$3"$'\n'*) return 0 ;; esac
    _SSL_ROOTS="$_SSL_ROOTS$1	$2	$3"$'\n'
}
if [ -n "$PROJECT" ] && { [ -z "$H" ] || [ "$PROJECT" != "$H" ]; }; then
    add_root "project" 0 "$PROJECT/.claude/skills"
    add_root "project" 0 "$PROJECT/.grok/skills"
    add_root "project" 0 "$PROJECT/.cursor/skills"
fi
if [ -n "$H" ]; then
    add_root "claude user" 1 "$H/.claude/skills"
    add_root "aitools harness" 1 "$H/.aitools/skills"
    add_root "cursor user" 1 "$H/.cursor/skills"
fi
if [ -n "$G" ]; then
    add_root "grok user" 0 "$G/skills"
    add_root "grok bundled" 0 "$G/bundled/skills"
fi

if ! command -v perl >/dev/null 2>&1; then
    _SSL_DONE=1
    fallback "perl is not installed"
    exit 0
fi

# The scan, parse, format and JSON escape run in one perl process. The program
# has no single quote (it sits in a single-quoted bash string): \x27 is used.
_rc=0
_SSL_MANIFEST="${H:+$H/.aitools/skills/.aitools-skills-manifest}"
# 2>/dev/null: perl warnings are silenced; a failure is reported by the exit
# code or an "SSL-ERROR <reason>" line on stdout, checked below
OUT=$(PERLIO=:perlio SSL_ROOTS="$_SSL_ROOTS" SSL_MANIFEST="$_SSL_MANIFEST" \
    SSL_SESSION_DIR="$_SSL_SESSION_DIR" SSL_EVENT="$_SSL_EVENT" perl -e '
use strict;
no warnings;
$SIG{__WARN__} = sub { };
my $BUDGET = 9000;
my $ok = eval { main(); 1 };
if (!$ok) { my $e = "$@"; $e =~ s/\s+/ /g; $e =~ s/\s+\z//; print "SSL-ERROR $e"; exit 3; }
exit 0;

sub skip_name { my ($n) = @_; return ($n =~ /^\./ || index($n, ".bak.") >= 0); }

sub subdirs {
    my ($d) = @_;
    opendir(my $h, $d) or return ();
    my @n = grep { !skip_name($_) && -d "$d/$_" } readdir($h);
    closedir($h);
    return sort { lc($a) cmp lc($b) or $a cmp $b } @n;
}

# find_skills: relative dirs holding SKILL.md, at most three levels deep
sub find_skills {
    my ($root, $rel, $depth, $out) = @_;
    my $dir = $rel eq "" ? $root : "$root/$rel";
    for my $n (subdirs($dir)) {
        my $r = $rel eq "" ? $n : "$rel/$n";
        if (-f "$root/$r/SKILL.md") { push @$out, $r; }
        elsif ($depth < 3) { find_skills($root, $r, $depth + 1, $out); }
    }
}

sub trim { my ($s) = @_; $s =~ s/^\s+//; $s =~ s/\s+\z//; return $s; }

# scalar_value: one YAML scalar from its first-line text and indented continuation lines
sub scalar_value {
    my ($v, @cont) = @_;
    my @c = map { trim($_) } @cont;
    my $val;
    if ($v =~ /^[>|][+-]?[0-9]?\s*(?:#.*)?\z/) {
        $val = join(" ", @c);
    } elsif ($v =~ /^"/) {
        my $s = join(" ", $v, @c);
        $val = ($s =~ /^"((?:[^"\\]|\\.)*)"/s) ? $1 : substr($s, 1);
        $val =~ s/\\(.)/($1 eq "n" || $1 eq "t") ? " " : $1/ge;
    } elsif ($v =~ /^\x27/) {
        my $s = join(" ", $v, @c);
        $val = ($s =~ /^\x27((?:[^\x27]|\x27\x27)*)\x27/s) ? $1 : substr($s, 1);
        $val =~ s/\x27\x27/\x27/g;
    } else {
        $val = join(" ", $v, @c);
    }
    $val =~ s/\s+/ /g;
    $val = trim($val);
    utf8::decode($val);
    return $val;
}

# frontmatter: (name, description) from the lines between the first two --- lines
sub frontmatter {
    my ($file) = @_;
    open(my $fh, "<:raw", $file) or return ("", "");
    my @l;
    my $started = 0;
    while (my $x = <$fh>) {
        last if $. > 200;
        $x =~ s/\r?\n\z//;
        if (!$started) {
            $x =~ s/^\xEF\xBB\xBF//;
            last unless $x =~ /^---\s*\z/;
            $started = 1;
            next;
        }
        last if $x =~ /^---\s*\z/;
        push @l, $x;
    }
    close($fh);
    my %v;
    for (my $i = 0; $i < @l; $i++) {
        next unless $l[$i] =~ /^(name|description)\s*:(.*)\z/;
        my ($k, $v) = ($1, trim($2));
        my @cont;
        my $j = $i + 1;
        while ($j < @l && $l[$j] =~ /^(?:\s|\z)/) { push @cont, $l[$j]; $j++; }
        $v{$k} = scalar_value($v, @cont) unless exists $v{$k};
    }
    return ($v{name} // "", $v{description} // "");
}

sub cut {
    my ($d, $cap) = @_;
    return "" if $cap == 0;
    return $d if length($d) <= $cap;
    my $c = substr($d, 0, $cap - 3);
    $c =~ s/\s+\z//;
    return $c . "...";
}

sub jesc {
    my ($s) = @_;
    $s =~ s{([\x00-\x1f\x7f"\\]|[^\x00-\x7f])}{
        my $c = $1; my $o = ord($c);
        $c eq "\"" ? "\\\"" : $c eq "\\" ? "\\\\" : $c eq "\n" ? "\\n" :
        $o > 0xFFFF ? sprintf("\\u%04x\\u%04x", 0xD800 + (($o - 0x10000) >> 10), 0xDC00 + (($o - 0x10000) & 0x3FF)) :
        sprintf("\\u%04x", $o)
    }ge;
    return $s;
}

sub main {
    my @roots;
    for my $line (split /\n/, $ENV{SSL_ROOTS} // "") {
        next if $line eq "";
        my ($label, $check, $path) = split /\t/, $line, 3;
        my $disp = $path;
        utf8::decode($disp);
        push @roots, { label => $label, check => $check, path => $path, disp => $disp };
    }
    my %retired;
    my $mpath = $ENV{SSL_MANIFEST} // "";
    if ($mpath ne "" && open(my $m, "<:raw", $mpath)) {
        while (my $x = <$m>) {
            $x =~ s/\r?\n\z//;
            next if $x =~ /^#/;
            my ($n, $s) = split /\t/, $x;
            if (defined $s && $s eq "retired") {
                utf8::decode($n);
                $retired{$n} = 1;
            }
        }
        close($m);
    }
    my (@listed, %seen);
    my $total = 0;
    for my $ri (0 .. $#roots) {
        my $r = $roots[$ri];
        my @rels;
        find_skills($r->{path}, "", 1, \@rels);
        my @ents;
        for my $rel (@rels) {
            my ($cont, $leaf) = ($rel =~ m{^(.*)/([^/]+)\z}) ? ($1, $2) : ("", $rel);
            my ($cont_d, $leaf_d) = ($cont, $leaf);
            utf8::decode($cont_d);
            utf8::decode($leaf_d);
            my ($name, $desc) = frontmatter("$r->{path}/$rel/SKILL.md");
            $name = $leaf_d if $name eq "";
            next if $r->{check} && ($retired{$name} || $retired{$leaf_d});
            $total++;
            next if $seen{$name}++;
            push @ents, { root => $ri, cont => $cont_d, leaf => $leaf_d, name => $name, desc => $desc };
        }
        push @listed, sort { ($a->{cont} ne "") <=> ($b->{cont} ne "") or $a->{cont} cmp $b->{cont}
            or lc($a->{leaf}) cmp lc($b->{leaf}) or $a->{leaf} cmp $b->{leaf} } @ents;
    }
    my $scanned = @roots ? join(", ", map { $_->{disp} } @roots) : "none (no skill directory exists)";
    my $event = ($ENV{SSL_EVENT} // "") eq "PostToolUse" ? "PostToolUse" : "SubagentStart";
    my $when = $event eq "PostToolUse" ? "at this subagent\x27s first tool call" : "when this subagent started";
    my $head = $event eq "PostToolUse"
        ? "[skills-list] Skills available to you, gathered at this subagent\x27s first tool call by the aitools hook subagent-skills-list.sh, because Grok Build delivers no SubagentStart context (user rule delegation.md, D-DEL15). To use one, Read its SKILL.md and follow it."
        : "[skills-list] Skills available to you, gathered when this subagent started by the aitools hook subagent-skills-list.sh (user rule delegation.md, D-DEL15). To use one, Read its SKILL.md and follow it.";
    my $text;
    my ($cap_used, $more) = (160, 0);
    if (!@listed) {
        $text = "[skills-list] The aitools hook subagent-skills-list.sh found no skills $when (user rule delegation.md, D-DEL15). Skill directories scanned: $scanned.";
    } else {
        my $build = sub {
            my ($cap, $show) = @_;
            my @out = ($head);
            my ($cur_root, $cur_cont) = (-1, "");
            for my $i (0 .. $show - 1) {
                my $e = $listed[$i];
                my $r = $roots[$e->{root}];
                if ($e->{root} != $cur_root) {
                    push @out, "$r->{disp} ($r->{label}; each skill is $r->{disp}/<dir>/SKILL.md):";
                    ($cur_root, $cur_cont) = ($e->{root}, "");
                }
                if ($e->{cont} ne $cur_cont) {
                    push @out, "$r->{disp}/$e->{cont} ($r->{label}, nested; each skill is $r->{disp}/$e->{cont}/<dir>/SKILL.md):";
                    $cur_cont = $e->{cont};
                }
                my $line = "- $e->{name}";
                $line .= " [$e->{leaf}]" if $e->{leaf} ne $e->{name};
                my $d = cut($e->{desc}, $cap);
                $line .= ": $d" if $d ne "";
                push @out, $line;
            }
            my $n_more = @listed - $show;
            push @out, "($n_more more skills not listed: list the SKILL.md files under the directories above.)" if $n_more > 0;
            push @out, "Skill directories scanned: $scanned.";
            return join("\n", @out);
        };
        for my $cap (160, 150, 140, 130, 120, 110, 100, 90, 80, 70, 60, 0) {
            $cap_used = $cap;
            $text = $build->($cap, scalar @listed);
            last if length($text) <= $BUDGET;
        }
        if (length($text) > $BUDGET) {
            for (my $show = @listed - 1; $show >= 0; $show--) {
                $more = @listed - $show;
                $text = $build->(0, $show);
                last if length($text) <= $BUDGET;
            }
        }
    }
    my $shown = @listed - $more;
    my $truncated = ($cap_used != 160 || $more) ? 1 : 0;
    print "{\"hookSpecificOutput\":{\"hookEventName\":\"$event\",\"additionalContext\":\"" . jesc($text) . "\"}}\n";
    my $sd = $ENV{SSL_SESSION_DIR} // "";
    if ($sd ne "" && open(my $ev, ">>", "$sd/events.jsonl")) {
        my @t = gmtime();
        printf $ev "{\"t\":\"%04d-%02d-%02dT%02d:%02d:%02dZ\",\"type\":\"hook_fire\",\"src\":\"ssl\",\"event\":\"%s\",\"d\":{\"skills\":%d,\"total\":%d,\"chars\":%d,\"truncated\":%d}}\n",
            $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0], $event, $shown, $total, length($text), $truncated;
        close($ev);
    }
}
' 2>/dev/null) || _rc=$?

case "$OUT" in
    '{"hookSpecificOutput":'*)
        if [ "$_rc" -eq 0 ]; then
            _SSL_DONE=1
            printf '%s\n' "$OUT"
            exit 0
        fi
        ;;
esac
_SSL_DONE=1
case "$OUT" in
    "SSL-ERROR "*) fallback "the scan failed: ${OUT#SSL-ERROR }" ;;
    *) fallback "the scan failed: perl exit $_rc" ;;
esac
exit 0
