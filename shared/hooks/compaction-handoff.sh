#!/usr/bin/env bash
# compaction-handoff.sh -- Stop, PreCompact, PostCompact, SessionStart(compact)
# and PostToolUse hook: carry the /handoff across a context compaction
#
# Intent: **Purpose**: Keep a session's handoff reachable after its context is
# compacted, in Grok Build and Claude Code (commander GB-3, aitools
# plans/grok-build-context-management.md: "for compaction we may want to use
# pre/post hooks for our /handoff skill"): at every turn end it saves the last
# assistant reply (where a /handoff is written) to a file; before a compaction
# it snapshots that reply, records the session's transcript path and, in Claude
# Code, tells the summary what to keep word for word; after the compaction it
# puts a factual note in the model's context that names the saved reply, the
# transcript and the /handoff steps for the accepting agent. **Scope**: Saving
# and snapshotting the last reply, the compaction record, the post-compaction
# marker and its one-time delivery, the note and summary texts. NOT the
# compaction settings (Grok Build config.toml, Claude Code settings). NOT the
# accepting agent's steps themselves (the /handoff skill, section "After
# /compact: the accepting agent"; the note points there). NOT blocking or
# delaying a compaction or a turn end. **Audience**: Every agent in Claude Code
# and Grok Build whose session is compacted (reads the note); agents
# maintaining the harness hooks; the tests in
# tests/hooks/test-compaction-handoff.sh.
#
# Hook contract:
#   - Registered five times in the manifest: Stop, PreCompact and PostCompact
#     with matcher "", SessionStart with matcher "compact", PostToolUse with
#     matcher "". It dispatches on the payload's "hook_event_name" (both
#     harnesses send the PascalCase name); any other event, or none (empty or
#     malformed input), -> exit 0, no output
#   - Session id: "session_id", else "sessionId", else $GROK_SESSION_ID,
#     reduced to [A-Za-z0-9._-] ("." and ".." count as none); no id -> exit 0,
#     no output. Harness: grok when $GROK_HOOK_EVENT is non-empty, else claude
#   - JSON string values are unescaped before use and escaped again on output
#   - Exit 0 always, also on an internal error (one stderr line then). No mode
#     variable: it never blocks (no "decision", never exit 2), so the observe /
#     enforce rollout (.claude/rules/hook-rollout.md) does not apply
#
# Per event:
#   - Stop (both harnesses): acts only when "reason" is absent or "end_turn"
#     (Grok's session-end Stop is "shutdown"), the payload has no top-level
#     "subagentType" and "lastAssistantMessage" / "last_assistant_message" is
#     non-empty. Saves the text to <state>/<id>.last-reply.txt, overwritten each
#     turn through a temp file and a rename (a reader never sees half a file).
#     No stdout: a Stop hook that prints JSON or exits 2 keeps the agent working
#   - PreCompact: copies <id>.last-reply.txt, when present, to
#     <id>.precompact-reply.txt (the snapshot the note names; a later Stop does
#     not touch it); writes the record <id>.json (UTC time, trigger from
#     "trigger" or "source", transcript path, cwd, harness, snapshot path and
#     the time the reply was saved); prints plain text (not JSON, at most 1,500
#     characters) that Claude Code uses as instructions for the summary
#   - PostCompact: Grok Build -> writes the marker <id>.pending (it holds the
#     record path; a missing or stale record is written first). Claude Code ->
#     nothing. No stdout
#   - SessionStart with "source" "compact": prints {"hookSpecificOutput":
#     {"hookEventName":"SessionStart","additionalContext":"<note>"}} and removes
#     <id>.pending. Any other source -> exit 0, no output
#   - PostToolUse: no <id>.pending -> exit 0, no output (fast path). Else prints
#     {"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":
#     "<note>"}} once: <id>.delivered is created exclusively first, so of two
#     parallel tool calls only one prints, and it stays (and the fast path stays
#     silent) when the marker cannot be removed (one stderr line)
#   - The note (at most 2,000 characters) states facts: when and how the context
#     was compacted, that the summary is lossy, where the saved reply is (only
#     when the snapshot exists), where the transcript is, and that the /handoff
#     skill lists the steps to resume. It uses the record when one exists (on
#     SessionStart only one at most 30 minutes old), else the payload's
#     transcript path and the current time
#
# Measured behaviour (aitools .aitools/channel/handoffs/2026-12-10_91343f5b-missions/:
# baf2-6-hooks/b2eb-1-gbprobe-report.md sections (d), (g), Grok Build 2.0.15
# daemon route; baf2-6-hooks/b2eb-2-ccprobe-report.md section (b), Claude Code
# 2.1.339; baf2-5-compaction-tests/baf2-5-compaction-tests-report.md):
#   - Grok Build: PreCompact and PostCompact carry "source" ("manual"; "auto"
#     not observed), "sessionId" / "session_id" and "transcriptPath" /
#     "transcript_path"; their output reaches no model, and SessionStart does
#     not fire after a compaction. A marker written by PostCompact and turned
#     into PostToolUse additionalContext by the next tool call reaches the
#     model. Auto-compaction cannot be disabled for hosted models and lost the
#     last assistant reply in both samples, so the reply is saved from Stop's
#     "lastAssistantMessage" (Grok clips it at 32,768 characters); a turn-end
#     Stop has "reason" "end_turn", the session-end Stop "shutdown". The
#     transcript path a summary names may not exist (headless runs store the
#     session in agent-host/sessions/<id>/session.sqlite); the note says so
#   - Claude Code: PreCompact carries "trigger" ("manual" / "auto"); its exit-0
#     plain stdout becomes instructions for the summary (both triggers). The
#     order is PreCompact, SessionStart(compact), PostCompact; SessionStart
#     with source "compact" reaches the model after both triggers, PostCompact
#     stdout only after a manual /compact. Stop carries "last_assistant_message"
#     (hooks docs, "Stop input", read 2026-12-10) and no "reason"
#   - Injected text is written as facts, not commands: Claude Code's hooks docs
#     say text "framed as out-of-band system commands can trigger Claude's
#     prompt-injection defenses" (b2eb-2-ccprobe-report.md section a.2)
#
# State directory: ${TMPDIR:-/tmp}/aitools-hooks-${USER:-user}/compaction/
# (user name reduced to [A-Za-z0-9._-]), mode 0700, refused when a symlink,
# wrong permissions (POSIX), or owned by another user. Files (mode 0600):
# <id>.last-reply.txt, <id>.precompact-reply.txt, <id>.json, <id>.pending,
# <id>.delivered. Session-ephemeral and machine-local: whenever a record is
# written, this hook's files older than 7 days there are removed (best effort);
# the OS temp cleanup may remove them sooner.
#
# Telemetry: one hook_fire event, src "chf", d {"event":"<event>","harness":
# "grok|claude"}, appended to <session dir>/events.jsonl when the hook acted
# (saved, recorded, marked or printed) and <git toplevel of the payload cwd>/
# .scratch/.current-session names an existing directory; best effort. None on
# the PostToolUse fast path.
#
# Performance: the PostToolUse entry runs on every tool call in both harnesses.
# Its fast path uses bash builtins only: stdin is read with $(< /dev/stdin), the
# state directory is globbed for *.pending, and with no marker of this session
# it exits. Everything else runs in one perl process (PERLIO=:perlio: no CRLF
# layer under Strawberry Perl; no modules beyond Fcntl and Errno).
# Platform: macOS + Linux + Windows Git Bash (bash 3.2 compatible). On Windows
# the paths given to perl and printed in the note are in mixed form (C:/...)
# through cygpath -m.

set -euo pipefail

_CHF_DONE=0
_CHF_EVENT=""

_chf_on_exit() {
    set +e
    if [ "$_CHF_DONE" != 1 ]; then
        _CHF_DONE=1
        printf 'compaction-handoff: stopped on an internal error (event %s)\n' "${_CHF_EVENT:-unknown}" >&2
    fi
    exit 0
}
trap _chf_on_exit EXIT

# _chf_quiet_exit: end with no output
_chf_quiet_exit() {
    _CHF_DONE=1
    exit 0
}

# $(< file) is bash's own read: no external command, and no fork in bash 5.2.
INPUT=$(< /dev/stdin)

# --- Event dispatch. Only an unescaped key matches: in a JSON string value the
# quotes are escaped. PostToolUse first: it is by far the most frequent.
case "$INPUT" in
    *'"hook_event_name":"PostToolUse"'*|*'"hook_event_name": "PostToolUse"'*) _CHF_EVENT="PostToolUse" ;;
    *'"hook_event_name":"Stop"'*|*'"hook_event_name": "Stop"'*) _CHF_EVENT="Stop" ;;
    *'"hook_event_name":"PreCompact"'*|*'"hook_event_name": "PreCompact"'*) _CHF_EVENT="PreCompact" ;;
    *'"hook_event_name":"PostCompact"'*|*'"hook_event_name": "PostCompact"'*) _CHF_EVENT="PostCompact" ;;
    *'"hook_event_name":"SessionStart"'*|*'"hook_event_name": "SessionStart"'*) _CHF_EVENT="SessionStart" ;;
    *) _chf_quiet_exit ;;
esac

_user="${USER:-${USERNAME:-${LOGNAME:-user}}}"
_user="${_user//[!A-Za-z0-9._-]/_}"
case "$_user" in
    ""|.|..) _user="user" ;;
esac
_tmp="${TMPDIR:-/tmp}"
STATE="${_tmp%/}/aitools-hooks-$_user/compaction"

# --- PostToolUse fast path: no undelivered marker matching this payload -> done
# (bash builtins only; Perl parses the JSON authoritatively for top-level session_id)
if [ "$_CHF_EVENT" = "PostToolUse" ]; then
    [ -d "$STATE" ] || _chf_quiet_exit
    _hit=0
    _gid=""
    if [ -n "${GROK_SESSION_ID:-}" ]; then
        _gid="${GROK_SESSION_ID//[!A-Za-z0-9._-]/_}"
    fi
    for _f in "$STATE"/*.pending; do
        [ -e "$_f" ] || continue
        _pid="${_f##*/}"
        _pid="${_pid%.pending}"
        case "$_pid" in
            *[!A-Za-z0-9._-]*|""|.|..) continue ;;
        esac
        [ ! -e "$STATE/$_pid.delivered" ] || continue
        _pat="${_pid//_/?}"
        case "$INPUT" in
            *'"'$_pat'"'*) _hit=1; break ;;
        esac
        if [ -n "$_gid" ] && [ "$_gid" = "$_pid" ]; then
            _hit=1
            break
        fi
    done
    [ "$_hit" = 1 ] || _chf_quiet_exit
fi

HARNESS="claude"
if [ -n "${GROK_HOOK_EVENT:-}" ]; then
    HARNESS="grok"
fi

# --- Paths for perl, in mixed form on Windows Git Bash
STATE_N="$STATE"
HOME_N="${HOME:-}"
GROK_N="${GROK_HOME:-${HOME:+$HOME/.grok}}"
PWD_N="$PWD"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        if command -v cygpath >/dev/null 2>&1; then
            # 2>/dev/null: a cygpath failure keeps the paths as they are; checked: four non-empty lines
            if _conv=$(cygpath -m "$STATE" "${HOME:-/}" "${GROK_N:-/}" "$PWD" 2>/dev/null); then
                _a="${_conv%%$'\n'*}"
                _r1="${_conv#*$'\n'}"
                _b="${_r1%%$'\n'*}"
                _r2="${_r1#*$'\n'}"
                _c="${_r2%%$'\n'*}"
                _d="${_r2#*$'\n'}"
                if [ -n "$_a" ] && [ -n "$_b" ] && [ -n "$_c" ] && [ -n "$_d" ] && [ "$_r2" != "$_r1" ] && [ "$_d" != "$_r2" ]; then
                    STATE_N="$_a"
                    if [ -n "${HOME:-}" ]; then
                        HOME_N="$_b"
                    fi
                    if [ -n "$GROK_N" ]; then
                        GROK_N="$_c"
                    fi
                    PWD_N="$_d"
                fi
            fi
        fi
        ;;
esac

if ! command -v perl >/dev/null 2>&1; then
    _CHF_DONE=1
    printf 'compaction-handoff: perl is not installed; %s did nothing\n' "$_CHF_EVENT" >&2
    exit 0
fi

# Everything below runs in one perl process, which reports its own failures on
# stderr and exits 0. The program has no single quote (it sits in a
# single-quoted bash string): \x27 is used.
_rc=0
printf '%s' "$INPUT" | PERLIO=:perlio CHF_EVENT="$_CHF_EVENT" CHF_HARNESS="$HARNESS" \
    CHF_STATE="$STATE_N" CHF_HOME="$HOME_N" CHF_GROK_HOME="$GROK_N" CHF_PWD="$PWD_N" perl -e '
use strict;
no warnings;
use Errno;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
$SIG{__WARN__} = sub { };
binmode(STDIN);
binmode(STDOUT);

my $EVENT = $ENV{CHF_EVENT} // "";
my $HARNESS = ($ENV{CHF_HARNESS} // "") eq "grok" ? "grok" : "claude";
my $ID = "";
my $STATE = $ENV{CHF_STATE} // "";
my $IS_WIN = ($^O eq "MSWin32" || $^O eq "msys" || $^O eq "cygwin");
my $STALE_MIN = 30;       # SessionStart and PostCompact ignore an older record
my $NOTE_MAX = 2000;      # characters of the note
my $SUMMARY_MAX = 1500;   # characters of the PreCompact summary instructions
my $out = "";
my $acted = 0;
my $payload_cwd = "";

my $ok = eval { main(); 1 };
if (!$ok) {
    my $e = "$@";
    $e =~ s/\s+/ /g;
    $e =~ s/\s+\z//;
    print STDERR "compaction-handoff: $EVENT: $e\n";
    exit 0;
}
print $out if $out ne "";
telemetry() if $acted;
exit 0;

sub warnline { print STDERR "compaction-handoff: $_[0]\n"; }

sub utc {
    my @t = gmtime($_[0]);
    return sprintf("%04d-%02d-%02dT%02d:%02d:%02dZ", $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]);
}

# --- A small JSON parser: objects, arrays, strings (decoded to UTF-8 bytes),
# numbers, true/false (refs) and null (undef). No module is needed.
my $J;
sub jerr { die "the payload is not valid JSON (offset " . (pos($J) // 0) . ")\n"; }
sub jws { $J =~ /\G[ \t\r\n]*/gc; }
sub jstr {
    my $s = "";
    while (1) {
        if ($J =~ /\G([^"\\]+)/gc) { $s .= $1; next; }
        if ($J =~ /\G"/gc) { return $s; }
        if ($J =~ /\G\\(["\\\/bfnrt])/gc) {
            my %m = ("\"" => "\"", "\\" => "\\", "/" => "/", b => "\b", f => "\f", n => "\n", r => "\r", t => "\t");
            $s .= $m{$1};
            next;
        }
        if ($J =~ /\G\\u([0-9a-fA-F]{4})/gc) {
            my $c = hex($1);
            if ($c >= 0xD800 && $c <= 0xDBFF && $J =~ /\G\\u([dD][c-fC-F][0-9a-fA-F]{2})/gc) {
                $c = 0x10000 + (($c - 0xD800) << 10) + (hex($1) - 0xDC00);
            }
            my $ch = chr($c);
            utf8::encode($ch);
            $s .= $ch;
            next;
        }
        jerr();
    }
}
sub jval {
    jws();
    if ($J =~ /\G\{/gc) {
        my %h;
        jws();
        return \%h if $J =~ /\G\}/gc;
        while (1) {
            jws();
            $J =~ /\G"/gc or jerr();
            my $k = jstr();
            jws();
            $J =~ /\G:/gc or jerr();
            $h{$k} = jval();
            jws();
            next if $J =~ /\G,/gc;
            last if $J =~ /\G\}/gc;
            jerr();
        }
        return \%h;
    }
    if ($J =~ /\G\[/gc) {
        my @a;
        jws();
        return \@a if $J =~ /\G\]/gc;
        while (1) {
            push @a, jval();
            jws();
            next if $J =~ /\G,/gc;
            last if $J =~ /\G\]/gc;
            jerr();
        }
        return \@a;
    }
    return jstr() if $J =~ /\G"/gc;
    return $1 if $J =~ /\G(-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?)/gc;
    if ($J =~ /\G(true|false|null)/gc) {
        return $1 eq "true" ? \1 : $1 eq "false" ? \0 : undef;
    }
    jerr();
}
sub jparse {
    $J = $_[0];
    pos($J) = 0;
    my $v = jval();
    jws();
    jerr() if pos($J) != length($J);
    return $v;
}

# jesc: escape for a JSON string value; non-ASCII as \u escapes
sub jesc {
    my ($s) = @_;
    utf8::decode($s);
    $s =~ s{([\x00-\x1f\x7f"\\]|[^\x00-\x7f])}{
        my $c = $1; my $o = ord($c);
        $c eq "\"" ? "\\\"" : $c eq "\\" ? "\\\\" : $c eq "\n" ? "\\n" :
        $o > 0xFFFF ? sprintf("\\u%04x\\u%04x", 0xD800 + (($o - 0x10000) >> 10), 0xDC00 + (($o - 0x10000) & 0x3FF)) :
        sprintf("\\u%04x", $o)
    }ge;
    return $s;
}

# clen: length in characters of a UTF-8 byte string
sub clen { my ($s) = @_; utf8::decode($s); return length($s); }

# s_of: the first non-empty string value among the keys
sub s_of {
    my ($h, @keys) = @_;
    for my $k (@keys) {
        my $v = $h->{$k};
        return $v if defined($v) && !ref($v) && $v ne "";
    }
    return "";
}

sub read_file {
    my ($p) = @_;
    open(my $fh, "<:raw", $p) or return undef;
    local $/;
    my $d = <$fh>;
    close($fh);
    return $d // "";
}

# write_atomic: write through a 0600 exclusive temp file in the same directory, then rename
sub write_atomic {
    my ($path, $data) = @_;
    my $tmp = "$path.tmp.$$";
    unlink($tmp) if -e $tmp || -l $tmp;
    my $fh;
    sysopen($fh, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600) or die "cannot write $tmp: $!\n";
    binmode($fh);
    if (!(print $fh $data) || !close($fh)) {
        my $e = "$!";
        unlink($tmp);
        die "cannot write $tmp: $e\n";
    }
    if (!rename($tmp, $path)) {
        my $e = "$!";
        unlink($tmp);
        die "cannot rename $tmp to $path: $e\n";
    }
}

sub state_parent {
    my $p = $STATE;
    $p =~ s{/[^/]*\z}{};
    return $p;
}

# dir_is_safe: lstat-verified real directory owned by effective user, and 0700
# (no group/other bits) on POSIX. lstat checks only the final component, so
# macOS /tmp -> private/tmp stays valid.
sub dir_is_safe {
    my ($d) = @_;
    return 0 if !defined($d) || $d eq "" || -l $d;
    my @st = lstat($d);
    return 0 unless @st && -d _;
    return 0 unless $st[4] == $>;
    return 0 if !$IS_WIN && ($st[2] & 0077) != 0;
    return 1;
}

sub state_is_safe {
    my $parent = state_parent();
    return ($parent eq "" || dir_is_safe($parent)) && dir_is_safe($STATE);
}

sub ensure_state {
    die "no state directory (TMPDIR)\n" if $STATE eq "";
    my $parent = state_parent();
    for my $d ($parent, $STATE) {
        next if $d eq "";
        die "$d is a symlink; nothing saved\n" if -l $d;
        if (!-d $d) {
            mkdir($d, 0700) or (-d $d && !-l $d) or die "cannot create $d: $!\n";
        }
        die "$d is unsafe (symlink, permissions, or wrong owner); nothing saved\n" unless dir_is_safe($d);
    }
}

sub main {
    my $raw = do { local $/; <STDIN> };
    $raw = "" unless defined $raw;
    my $p = jparse($raw);
    die "the payload is not a JSON object\n" unless ref($p) eq "HASH";
    return unless s_of($p, "hook_event_name") eq $EVENT;
    my $raw_id = s_of($p, "session_id", "sessionId");
    $raw_id = ($ENV{GROK_SESSION_ID} // "") if $raw_id eq "";
    $raw_id =~ s/[^A-Za-z0-9._-]/_/g;
    return if $raw_id eq "" || $raw_id eq "." || $raw_id eq "..";
    $ID = $raw_id;
    $payload_cwd = s_of($p, "cwd");
    if ($EVENT eq "Stop") { do_stop($p); }
    elsif ($EVENT eq "PreCompact") { do_precompact($p); }
    elsif ($EVENT eq "PostCompact") { do_postcompact($p); }
    elsif ($EVENT eq "SessionStart") { do_sessionstart($p); }
    elsif ($EVENT eq "PostToolUse") { do_deliver($p); }
}

sub do_stop {
    my ($p) = @_;
    my $reason = s_of($p, "reason");
    return if $reason ne "" && $reason ne "end_turn";
    return if s_of($p, "subagentType", "subagent_type") ne "";
    my $msg = s_of($p, "lastAssistantMessage", "last_assistant_message");
    return if $msg eq "";
    ensure_state();
    write_atomic("$STATE/$ID.last-reply.txt", $msg);
    $acted = 1;
}

sub serialize_record {
    my ($r, $delivered) = @_;
    my @k = qw(session_id harness time trigger transcript_path cwd snapshot reply_saved_at written_by);
    my @parts = map {
        my $v = s_of($r, $_);
        "\"$_\":" . ($v eq "" ? "null" : "\"" . jesc($v) . "\"");
    } @k;
    push @parts, "\"delivered\":" . ($delivered ? "true" : "false");
    return "{" . join(",", @parts) . "}\n";
}

sub mark_delivered {
    my ($r) = @_;
    eval { write_atomic("$STATE/$ID.json", serialize_record($r, 1)); 1; }
        or warnline("cannot mark $STATE/$ID.json delivered: $@");
}

# write_record: snapshot the saved reply and write <id>.json; returns the record
sub write_record {
    my ($p, $by) = @_;
    my $last = "$STATE/$ID.last-reply.txt";
    my ($snap, $saved) = ("", "");
    my $reply = (-f $last && !-l $last) ? read_file($last) : undef;
    if (defined $reply) {
        my $m = (stat($last))[9];
        write_atomic("$STATE/$ID.precompact-reply.txt", $reply);
        $snap = "$STATE/$ID.precompact-reply.txt";
        $saved = utc($m) if $m;
    }
    my %r = (
        session_id => $ID, harness => $HARNESS, time => utc(time()),
        trigger => s_of($p, "trigger", "source"),
        transcript_path => s_of($p, "transcript_path", "transcriptPath"),
        cwd => s_of($p, "cwd"), snapshot => $snap, reply_saved_at => $saved, written_by => $by,
    );
    write_atomic("$STATE/$ID.json", serialize_record(\%r, 0));
    prune();
    return \%r;
}

# read_record: the record at <path> (default <id>.json) for this session, or undef;
# with $fresh, only an undelivered record written at most $STALE_MIN minutes ago
sub read_record {
    my ($path, $fresh) = @_;
    $path = "$STATE/$ID.json" if !defined($path) || $path eq "";
    return undef if -l $path || !-f $path;
    return undef if $fresh && (-M $path) * 1440 > $STALE_MIN;
    my $d = read_file($path);
    return undef unless defined $d;
    my $r = eval { jparse($d) };
    return undef unless ref($r) eq "HASH" && s_of($r, "session_id") eq $ID;
    return undef if $fresh && ref($r->{delivered}) eq "SCALAR" && ${$r->{delivered}};
    return $r;
}

# prune: best effort, this hook\x27s files older than 7 days are removed so the
# directory does not grow without bound; a failure is one stderr line
sub prune {
    my $dh;
    if (!opendir($dh, $STATE)) {
        warnline("cannot list $STATE to remove files older than 7 days: $!");
        return;
    }
    my @n = grep { /\.(?:last-reply\.txt|precompact-reply\.txt|json|pending|delivered)\z/ || /\.tmp\.[0-9]+\z/ } readdir($dh);
    closedir($dh);
    for my $n (@n) {
        my $f = "$STATE/$n";
        next if -l $f;
        next unless -f $f && -M $f > 7;
        unlink($f) or warnline("cannot remove $f (older than 7 days): $!");
    }
}

sub do_precompact {
    my ($p) = @_;
    ensure_state();
    my $r = write_record($p, "PreCompact");
    $out = summary_text($r);
    $acted = 1;
}

sub do_postcompact {
    my ($p) = @_;
    return if $HARNESS ne "grok";
    ensure_state();
    write_record($p, "PostCompact") unless read_record("", 1);
    my $deliv = "$STATE/$ID.delivered";
    if ((-e $deliv || -l $deliv) && !unlink($deliv)) {
        die "cannot remove $deliv, so the note would not be delivered: $!\n";
    }
    write_atomic("$STATE/$ID.pending", "$STATE/$ID.json\n");
    $acted = 1;
}

sub do_sessionstart {
    my ($p) = @_;
    return unless s_of($p, "source") eq "compact";
    my $safe = state_is_safe();
    if (!$safe) {
        my $parent = state_parent();
        if (-e $parent || -l $parent || -e $STATE || -l $STATE) {
            warnline("$STATE is unsafe (symlink, permissions, or wrong owner); ignoring saved compaction state");
        }
    }
    my $r = $safe ? read_record("", 1) : undef;
    my $note = note_text($r, $p);
    if ($safe) {
        my $pend = "$STATE/$ID.pending";
        if ((-e $pend || -l $pend) && !unlink($pend)) {
            warnline("cannot remove $pend: $!");
        }
        mark_delivered($r) if $r;
    }
    $out = "{\"hookSpecificOutput\":{\"hookEventName\":\"SessionStart\",\"additionalContext\":\"" . jesc($note) . "\"}}\n";
    $acted = 1;
}

sub do_deliver {
    my ($p) = @_;
    if (!state_is_safe()) {
        warnline("$STATE is unsafe (symlink, permissions, or wrong owner); skipping delivery");
        return;
    }
    my $pend = "$STATE/$ID.pending";
    my $deliv = "$STATE/$ID.delivered";
    return unless -f $pend && !-l $pend;   # no pending marker, or a parallel tool call delivered it already
    my $r = read_record("", 0);
    my $json = "{\"hookSpecificOutput\":{\"hookEventName\":\"PostToolUse\",\"additionalContext\":\"" . jesc(note_text($r, $p)) . "\"}}\n";
    my $fh;
    if (!sysopen($fh, $deliv, O_WRONLY | O_CREAT | O_EXCL, 0600)) {
        warnline("cannot create $deliv: $!") unless $!{EEXIST};
        return;
    }
    close($fh);
    if (!-e $pend) {   # delivered and removed by a parallel tool call just now
        unlink($deliv);
        return;
    }
    if (unlink($pend)) {
        unlink($deliv);
    } else {
        warnline("cannot remove $pend ($!); $deliv keeps the note from being printed again");
    }
    mark_delivered($r) if $r;
    $out = $json;
    $acted = 1;
}

sub summary_text {
    my ($r) = @_;
    my $base = "aitools compaction-handoff: the most recent handoff in this conversation (a reply written with the /handoff skill), every open session RFI (blocks headed \x27RFI <sid4>-<n>\x27), the commander\x27s latest orders and decisions in his exact words, and the work in flight (running delegates with names and ids, branches, PRs) are kept word for word in this summary.";
    my $snap = $r->{snapshot} ne "" ? " The last assistant reply before this compaction is saved word for word in $r->{snapshot}." : "";
    my $tp = $r->{transcript_path} ne "" ? " The transcript path of this session is $r->{transcript_path}." : "";
    for my $t ("$base$snap$tp", "$base$tp", $base) {
        return "$t\n" if clen($t) <= $SUMMARY_MAX;
    }
    return "$base\n";
}

sub note_text {
    my ($r, $p) = @_;
    my ($time, $trigger, $tp, $snap, $saved) = ("", "", "", "", "");
    if ($r) {
        $time = s_of($r, "time");
        $trigger = s_of($r, "trigger");
        $tp = s_of($r, "transcript_path");
        $snap = s_of($r, "snapshot");
        $saved = s_of($r, "reply_saved_at");
    }
    $tp = s_of($p, "transcript_path", "transcriptPath") if $tp eq "";
    $snap = "" unless $snap ne "" && -f $snap && !-l $snap;

    my $when;
    if ($time ne "") {
        my $how = ($trigger eq "manual" || $trigger eq "auto") ? "$trigger compaction"
            : $trigger ne "" ? "trigger: $trigger" : "trigger not recorded";
        $when = "This session\x27s context was compacted at $time ($how).";
    } else {
        $when = "This session\x27s context was compacted (time and trigger not recorded; this note was written at " . utc(time()) . ").";
    }
    my $s_snap = "";
    if ($snap ne "") {
        $s_snap = " The last assistant reply before the compaction (where a /handoff is, if one was written) is saved word for word in $snap";
        $s_snap .= " (saved at $saved)" if $saved ne "";
        $s_snap .= $HARNESS eq "grok" ? "; Grok Build\x27s compaction does not keep that reply." : ".";
    }
    my $db = "";
    if ($HARNESS eq "grok" && ($ENV{CHF_GROK_HOME} // "") ne "") {
        my $f = "$ENV{CHF_GROK_HOME}/agent-host/sessions/$ID/session.sqlite";
        $db = "; Grok Build stores this session in $f" if -f $f;
    }
    my ($s_tp_long, $s_tp_short);
    if ($tp ne "" && -e $tp) {
        $s_tp_short = " The full session transcript is $tp.";
        $s_tp_long = " The full session transcript is $tp (search it for a phrase; for Claude Code transcripts: python3 ~/.aitools/bin/read-session.py \"$tp\" --search \"<phrase>\").";
    } elsif ($tp ne "") {
        $s_tp_long = $s_tp_short = " The session transcript path in the hook payload is $tp, but no file was there when this note was written$db.";
    } else {
        $s_tp_long = $s_tp_short = " The hook payload named no session transcript$db.";
    }
    my $skill = "";
    my $home = $ENV{CHF_HOME} // "";
    if ($home ne "" && -f "$home/.claude/skills/handoff/SKILL.md") {
        $skill = " ($home/.claude/skills/handoff/SKILL.md)";
    }
    my $s_handoff = " The /handoff skill$skill, section \x27After /compact: the accepting agent\x27, lists the steps to resume: find the handoff (the last reply before the compaction, if one was written), check it against the transcript when an action depends on its exact words, re-read from the transcript what the summary compressed, re-check what may have changed (missions, branches, PRs), and reprint every open session RFI.";
    my $head = "[compaction-handoff] $when The summary above is compressed and lossy.";
    for my $t ("$head$s_snap$s_tp_long$s_handoff", "$head$s_snap$s_tp_short$s_handoff") {
        return $t if clen($t) <= $NOTE_MAX;
    }
    my $t = "$head$s_snap$s_tp_short$s_handoff";
    utf8::decode($t);
    $t = substr($t, 0, $NOTE_MAX - 3) . "...";
    utf8::encode($t);
    return $t;
}

# telemetry: best effort, one hook_fire line in the session dir named by
# <git toplevel>/.scratch/.current-session
sub telemetry {
    eval {
        my $d = $payload_cwd ne "" ? $payload_cwd : ($ENV{CHF_PWD} // "");
        $d =~ s{\\}{/}g;
        $d =~ s{/+\z}{};
        my $root = "";
        while ($d ne "") {
            if (-e "$d/.git") { $root = $d; last; }
            last unless $d =~ s{/[^/]*\z}{};
        }
        return 1 if $root eq "";
        my $ptr = read_file("$root/.scratch/.current-session");
        return 1 unless defined $ptr;
        ($ptr) = split(/\r?\n/, $ptr);
        $ptr = "" unless defined $ptr;
        $ptr =~ s/\s+\z//;
        return 1 if $ptr eq "";
        my $sd = ($ptr =~ m{^(?:/|[A-Za-z]:[\\/])}) ? $ptr : "$root/.scratch/$ptr";
        return 1 unless -d $sd;
        open(my $ev, ">>", "$sd/events.jsonl") or return 1;
        print $ev "{\"t\":\"" . utc(time()) . "\",\"type\":\"hook_fire\",\"src\":\"chf\",\"d\":{\"event\":\"$EVENT\",\"harness\":\"$HARNESS\"}}\n";
        close($ev);
        1;
    };
}
' || _rc=$?
_CHF_DONE=1
if [ "$_rc" -ne 0 ]; then
    printf 'compaction-handoff: %s failed (perl exit %d)\n' "$_CHF_EVENT" "$_rc" >&2
fi
exit 0
