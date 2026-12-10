#!/usr/bin/env bash
# subagent-skills-list.sh -- SubagentStart hook: inject the skills list
#
# Intent: **Purpose**: Give every subagent, at start, the list of skills it
# can load: each skill's name, description and SKILL.md location, gathered at
# run time by iterating the project, user and harness skill directories, so a
# delegate knows which skills exist without its delegation prompt listing them
# (commander GB-5, plans/grok-build-context-management.md). **Scope**: Scanning
# the skill directories, reading each SKILL.md frontmatter, formatting the list
# within the context budget, and the fallback text when the list cannot be
# built. NOT which skills a delegate must load (the delegation prompt, /delegate
# skill). NOT plugin skills. NOT the rule text that tells agents what to do
# when nothing was injected (user rule delegation.md, D-DEL14, "Skills list for
# delegates"). **Audience**: Every subagent in Claude Code and Grok Build (reads
# the injected text); agents maintaining the harness hooks; the tests in
# tests/hooks/test-subagent-skills-list.sh.
#
# Hook contract:
#   - SubagentStart hook, manifest matcher "" (every agent type)
#   - stdin: the hook payload JSON; only "cwd" is read, to find the project.
#     Empty or malformed input is tolerated (the process directory is used)
#   - stdout: one line, {"hookSpecificOutput":{"hookEventName":"SubagentStart",
#     "additionalContext":"<text>"}}; stderr: nothing, unless something failed
#     (then one diagnostic line)
#   - Exit 0 always, also on an internal error (an EXIT trap prints the
#     fallback text). No mode variable: it never blocks, so the observe /
#     enforce rollout (.claude/rules/hook-rollout.md) does not apply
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
# Telemetry: one hook_fire event (src "ssl") appended to <session dir>/events.jsonl
# when <git toplevel>/.scratch/.current-session exists; best effort.
#
# Performance: one perl process scans, parses, formats and JSON-escapes
# (PERLIO=:perlio: no CRLF layer under Strawberry Perl).
# Platform: macOS + Linux + Windows Git Bash (bash 3.2 compatible). On Windows
# the directory paths are printed in mixed form (C:/...) through cygpath -m, so
# a Read tool can open them.

set -euo pipefail

_SSL_DONE=0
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
    text="[skills-list] The aitools hook subagent-skills-list.sh could not build the skills list when this subagent started ($reason; user rule delegation.md, D-DEL14). Gather it yourself: list the SKILL.md files under the skill directories below (each skill is <directory>/<name>/SKILL.md, some one or two levels deeper), read the name and description in each file's frontmatter, and Read the SKILL.md of every skill your task needs. Skill directories that exist: $dirs."
    printf '{"hookSpecificOutput":{"hookEventName":"SubagentStart","additionalContext":"%s"}}\n' "$(json_escape "$text")"
    printf 'subagent-skills-list: %s\n' "$reason" >&2
    if [ -n "$_SSL_SESSION_DIR" ]; then
        # 2>/dev/null || true: best effort telemetry, deliberately unchecked; the
        # context is already on stdout and a failed append must not fail the hook
        printf '{"t":"%s","type":"hook_fire","src":"ssl","d":{"skills":0,"total":0,"chars":%d,"truncated":0,"fallback":1}}\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${#text}" >> "$_SSL_SESSION_DIR/events.jsonl" 2>/dev/null || true
    fi
}

_ssl_on_exit() {
    set +e
    if [ "$_SSL_DONE" != 1 ]; then
        _SSL_DONE=1
        fallback "the hook stopped on an internal error"
    fi
    exit 0
}
trap _ssl_on_exit EXIT

INPUT=$(cat)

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
        if [ -d "$_sd" ]; then
            _SSL_SESSION_DIR="$_sd"
        fi
    fi
fi

# --- Home directories, in mixed form on Windows Git Bash
H="$HOME"
G="${GROK_HOME:-$HOME/.grok}"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        if command -v cygpath >/dev/null 2>&1; then
            # 2>/dev/null: a cygpath failure keeps the paths as they are; checked: three non-empty lines
            if _conv=$(cygpath -m "$H" "$G" "$PROJECT" 2>/dev/null); then
                _h="${_conv%%$'\n'*}"
                _rest="${_conv#*$'\n'}"
                _g="${_rest%%$'\n'*}"
                _p="${_rest#*$'\n'}"
                if [ -n "$_h" ] && [ -n "$_g" ] && [ -n "$_p" ] && [ "$_rest" != "$_conv" ]; then
                    H="$_h"
                    G="$_g"
                    PROJECT="$_p"
                fi
            fi
        fi
        ;;
esac

# add_root <label> <check-retired 0|1> <path>: keep it when it exists and is new
add_root() {
    [ -d "$3" ] || return 0
    case "$_SSL_ROOTS" in *"	$3"$'\n'*) return 0 ;; esac
    _SSL_ROOTS="$_SSL_ROOTS$1	$2	$3"$'\n'
}
add_root "project" 0 "$PROJECT/.claude/skills"
add_root "project" 0 "$PROJECT/.grok/skills"
add_root "project" 0 "$PROJECT/.cursor/skills"
add_root "claude user" 1 "$H/.claude/skills"
add_root "aitools harness" 1 "$H/.aitools/skills"
add_root "cursor user" 1 "$H/.cursor/skills"
add_root "grok user" 0 "$G/skills"
add_root "grok bundled" 0 "$G/bundled/skills"

if ! command -v perl >/dev/null 2>&1; then
    _SSL_DONE=1
    fallback "perl is not installed"
    exit 0
fi

# The scan, parse, format and JSON escape run in one perl process. The program
# has no single quote (it sits in a single-quoted bash string): \x27 is used.
_rc=0
# 2>/dev/null: perl warnings are silenced; a failure is reported by the exit
# code or an "SSL-ERROR <reason>" line on stdout, checked below
OUT=$(PERLIO=:perlio SSL_ROOTS="$_SSL_ROOTS" SSL_MANIFEST="$H/.aitools/skills/.aitools-skills-manifest" \
    SSL_SESSION_DIR="$_SSL_SESSION_DIR" perl -e '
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
        push @roots, { label => $label, check => $check, path => $path };
    }
    my %retired;
    if (open(my $m, "<", $ENV{SSL_MANIFEST} // "")) {
        while (my $x = <$m>) {
            $x =~ s/\r?\n\z//;
            next if $x =~ /^#/;
            my ($n, $s) = split /\t/, $x;
            $retired{$n} = 1 if defined $s && $s eq "retired";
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
            my ($name, $desc) = frontmatter("$r->{path}/$rel/SKILL.md");
            $name = $leaf if $name eq "";
            next if $r->{check} && ($retired{$name} || $retired{$leaf});
            $total++;
            next if $seen{$name}++;
            push @ents, { root => $ri, cont => $cont, leaf => $leaf, name => $name, desc => $desc };
        }
        push @listed, sort { ($a->{cont} ne "") <=> ($b->{cont} ne "") or $a->{cont} cmp $b->{cont}
            or lc($a->{leaf}) cmp lc($b->{leaf}) or $a->{leaf} cmp $b->{leaf} } @ents;
    }
    my $scanned = @roots ? join(", ", map { $_->{path} } @roots) : "none (no skill directory exists)";
    my $text;
    my ($cap_used, $more) = (160, 0);
    if (!@listed) {
        $text = "[skills-list] The aitools hook subagent-skills-list.sh found no skills when this subagent started (user rule delegation.md, D-DEL14). Skill directories scanned: $scanned.";
    } else {
        my $build = sub {
            my ($cap, $show) = @_;
            my @out = ("[skills-list] Skills available to you, gathered when this subagent started by the aitools hook subagent-skills-list.sh (user rule delegation.md, D-DEL14). To use one, Read its SKILL.md and follow it.");
            my ($cur_root, $cur_cont) = (-1, "");
            for my $i (0 .. $show - 1) {
                my $e = $listed[$i];
                my $r = $roots[$e->{root}];
                if ($e->{root} != $cur_root) {
                    push @out, "$r->{path} ($r->{label}; each skill is $r->{path}/<dir>/SKILL.md):";
                    ($cur_root, $cur_cont) = ($e->{root}, "");
                }
                if ($e->{cont} ne $cur_cont) {
                    push @out, "$r->{path}/$e->{cont} ($r->{label}, nested; each skill is $r->{path}/$e->{cont}/<dir>/SKILL.md):";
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
    print "{\"hookSpecificOutput\":{\"hookEventName\":\"SubagentStart\",\"additionalContext\":\"" . jesc($text) . "\"}}\n";
    my $sd = $ENV{SSL_SESSION_DIR} // "";
    if ($sd ne "" && open(my $ev, ">>", "$sd/events.jsonl")) {
        my @t = gmtime();
        printf $ev "{\"t\":\"%04d-%02d-%02dT%02d:%02d:%02dZ\",\"type\":\"hook_fire\",\"src\":\"ssl\",\"d\":{\"skills\":%d,\"total\":%d,\"chars\":%d,\"truncated\":%d}}\n",
            $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0], $shown, $total, length($text), $truncated;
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
