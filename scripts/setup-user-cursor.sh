#!/usr/bin/env bash
# setup-user-cursor.sh — Sets up Cursor CLI + dependencies on macOS/Linux
# Safe to re-run — checks each step and skips what's already done.
# Install commands reference: /tool-registry skill
#
# Does six things:
#   1. Installs ripgrep (rg) if not already present (required by Cursor CLI)
#   2. Installs Cursor CLI (agent command) if not already present
#   3. Leaves ~/.cursor/cli-config.json untouched (retired: Grok Build reads ~/.grok/config.toml)
#   4. When ~/.cursor exists: cleans zombie ~/.cursor/AGENTS.md relay sections
#      (verified backup first), fans harness rules (~/.aitools/rules) out to
#      ~/.cursor/rules/*.mdc, and deploys ~/.aitools/instructions/USER.md to
#      ~/.cursor/rules/user-preferences.mdc (alwaysApply: true)
#   5. When ~/.cursor exists: fans harness skills (~/.aitools/skills) out to
#      ~/.cursor/skills ONLY in cursor-cloud (on local, Cursor uses ~/.agents/skills,
#      and the old aitools copies in ~/.cursor/skills are backed up and removed)
#   6. When ~/.grok ($GROK_HOME) exists: merges managed fleet defaults
#      ([compat.cursor] = false) + profile.json grok.config into config.toml
#
# ~/.cursor/cli-config.json: no longer written. An existing file is left unchanged.
# ~/.grok/config.toml:
#   Managed: managed fleet defaults ([compat.cursor] {rules,agents,skills,hooks,mcps} = false)
#     + every leaf of profile.json grok.config (profile overrides defaults)
#   Preserved: every other byte of config.toml -- other keys, tables, comments,
#     blank lines, key spelling, spacing and trailing comments of managed keys
# ~/.cursor/rules/ (additive deploy, pruned against the rules manifest):
#   Managed: one <name>.mdc per ~/.aitools/rules/<name>.md that
#            ~/.aitools/rules/.aitools-rules-manifest does not retire
#            (staged from aitools shared/rules/), plus
#            user-preferences.mdc from ~/.aitools/instructions/USER.md,
#            and any rule the manifest does not list. *.bak.* backups,
#            hidden files (the manifest) and non-.md files are not
#            fanned out; names are compared case-insensitively.
#   Removed (backup kept): <name>.mdc of a retired rule, only if the fan-out
#            created it (the aitools-fanout marker line, or, for files from
#            before the marker, the same content as the conversion of the
#            harness copy or of one of its *.bak.* backups) and a backup with
#            the same text exists beside it; any other file of such a name is
#            kept with a warning and an ACTION row (Cursor still loads it)
#   Preserved: every other ~/.cursor/rules/ file
#   No manifest: every rule fanned out, none removed (info log). A first line
#   other than the v1 header: the same, plus a WARN log and an ACTION row (run
#   aitools). An unreadable manifest: ERROR row, the fan-out continues.
#   Location and format: S3-H-Cursor-research.md (.aitools/channel/handoffs/
#   2026-10-21_10cf255a-c-missions/S3-H-Cursor/)
# ~/.cursor/skills/ (step 5): plans/skills-and-rules-fanout.md section 3.4;
#   a skill directory this fan-out did not create is never overwritten or removed
#   Local (RFI d8de-3, fanout_prune_local_skills in aitools-lib.sh):
#   Removed (backup in ~/.cursor/skills.bak.<UTC>/, newest 5 kept): a directory
#            whose name (any case) is a skill in ~/.aitools/skills or a retired
#            one, when every file in it equals the harness file or one of its
#            *.bak.* backups, or the whole directory equals a
#            ~/.aitools/skills/<name>.bak.* directory
#   Kept with a warning and an ACTION row: any other directory of such a name
#   Preserved: other directories, symlinks (never followed), ~/.cursor/skills itself;
#            no ~/.aitools/skills: nothing removed

# --- BEGIN cursor body (extracted by build-deploy) ---
set -euo pipefail

# --- Flag parsing ---
DRY_RUN=false
FORCE=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        --force)   FORCE=true ;;
    esac
done
[ "${AITOOLS_DRY_RUN:-}" = "1" ] && DRY_RUN=true

# --- Shared library ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-user-cursor"

# --- OS guard ---
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use ${SCRIPT_NAME}.ps1 instead."
        exit 1 ;;
esac

[ "$DRY_RUN" = "true" ] && log "[DRY RUN] Preview mode -- no files will be written"

# Log captured command output to the log file as detail lines (blank lines skipped).
write_output_detail() {  # label, output
    local line
    while IFS= read -r line; do
        if [ -n "${line// /}" ]; then log_detail "$1: $line"; fi
    done <<< "$2"
}

CURSOR_DIR="$HOME/.cursor"

# Track status for summary (plain vars -- bash 3.2 compat, no associative arrays)
STATUS_ripgrep=""
STATUS_cursorCli=""

# --- 1. ripgrep (rg) ---

log "Step 1: ripgrep (rg)"

if [ "$DRY_RUN" = "true" ]; then
    if command -v rg &>/dev/null; then
        RG_VERSION=$(rg --version | sed -n '1p')
        log "[DRY RUN] ripgrep already installed: $RG_VERSION"
        STATUS_ripgrep="already installed ($RG_VERSION)"
    else
        log "[DRY RUN] Would install ripgrep via brew"
        STATUS_ripgrep="would install"
    fi
else
    if command -v rg &>/dev/null; then
        RG_VERSION=$(rg --version | sed -n '1p')
        log_ok "Already installed: $RG_VERSION"
        STATUS_ripgrep="already installed ($RG_VERSION)"
    else
        if command -v brew &>/dev/null; then
            log "Installing ripgrep via brew..."
            # Exit code decides (C-F2). On failure error_reason logs the output
            # as detail (and takes the reason from it); on success it is logged here.
            if rg_out=$(brew install ripgrep 2>&1); then rg_rc=0; else rg_rc=$?; fi
            hash -r

            if [ "$rg_rc" -ne 0 ]; then
                STATUS_ripgrep="FAILED (exit $rg_rc)"
                write_error "cursor cli" "ripgrep install failed" "$(error_reason "$rg_out" "$rg_rc")"
            elif command -v rg &>/dev/null; then
                write_output_detail "brew-install-ripgrep" "$rg_out"
                RG_VERSION=$(rg --version | sed -n '1p')
                log_ok "Installed: $RG_VERSION"
                STATUS_ripgrep="installed ($RG_VERSION)"
            else
                write_output_detail "brew-install-ripgrep" "$rg_out"
                STATUS_ripgrep="installed (restart terminal to verify)"
                write_action "cursor cli" "ripgrep installed but not on PATH -- restart the terminal" "Restart the terminal, then check: rg --version"
            fi
        else
            STATUS_ripgrep="SKIPPED (brew not found)"
            write_action "cursor cli" "ripgrep missing (Homebrew not found) -- install ripgrep, then run aitools again" "Install ripgrep (rg), then run aitools again"
        fi
    fi
fi

# --- 2. Cursor CLI (agent) ---

log "Step 2: Cursor CLI (agent)"

if [ "$DRY_RUN" = "true" ]; then
    if command -v agent &>/dev/null; then
        AGENT_VERSION=$(agent --version | sed -n '1p')
        log "[DRY RUN] Cursor CLI already installed: $AGENT_VERSION"
        STATUS_cursorCli="already installed ($AGENT_VERSION)"
        write_summary OK "cursor cli" "${AGENT_VERSION:0:30}"
    else
        log "[DRY RUN] Would install Cursor CLI"
        STATUS_cursorCli="would install"
        write_summary OK "cursor cli" "dry-run: would install"
    fi
else
    if command -v agent &>/dev/null; then
        AGENT_VERSION=$(agent --version | sed -n '1p')
        log_ok "Already installed: $AGENT_VERSION"
        STATUS_cursorCli="already installed ($AGENT_VERSION)"
        write_summary OK "cursor cli" "${AGENT_VERSION:0:30}"
    else
        log "Installing Cursor CLI..."
        # Exit code decides (pipefail: a curl failure fails the pipeline). On
        # failure error_reason logs the output as detail; on success it is logged here.
        cursor_rc=0
        cursor_out=$({ curl https://cursor.com/install -fsS | bash; } 2>&1) || cursor_rc=$?
        hash -r

        if [ "$cursor_rc" -ne 0 ]; then
            STATUS_cursorCli="FAILED (exit $cursor_rc)"
            write_error "cursor cli" "Cursor CLI installer failed" "$(error_reason "$cursor_out" "$cursor_rc")"
        elif command -v agent &>/dev/null; then
            write_output_detail "cursor-installer" "$cursor_out"
            AGENT_VERSION=$(agent --version | sed -n '1p')
            log_ok "Installed: $AGENT_VERSION"
            STATUS_cursorCli="installed ($AGENT_VERSION)"
            write_summary OK "cursor cli" "${AGENT_VERSION:0:30}"
        else
            write_output_detail "cursor-installer" "$cursor_out"
            STATUS_cursorCli="installed (restart terminal to verify)"
            write_action "cursor cli" "Cursor CLI installed but 'agent' not on PATH -- restart the terminal" "Restart the terminal, then check: agent --version"
        fi
    fi
fi

# --- 2b. Manage the agent -> cursor-agent symlink (harness-owned) ---
# The Cursor installer provides `cursor-agent`; the harness owns the `agent`
# shim so `agent` deterministically means Cursor, never a stale grok symlink.
if [ "$DRY_RUN" != "true" ]; then
    LOCAL_BIN="$HOME/.local/bin"
    if [ -x "$LOCAL_BIN/cursor-agent" ]; then
        if [ ! -e "$LOCAL_BIN/agent" ] || [ "$(readlink "$LOCAL_BIN/agent" 2>/dev/null || true)" != "cursor-agent" ]; then
            ln -sfn cursor-agent "$LOCAL_BIN/agent"
            log_ok "Linked agent -> cursor-agent in $(display_path "$LOCAL_BIN")"
        fi
    fi
    # Detection: warn if `agent` still resolves to grok (PATH-order regression).
    RESOLVED_AGENT="$(command -v agent 2>/dev/null || true)"
    case "$RESOLVED_AGENT" in
        "$HOME/.grok/"*)
            write_action "cursor cli" "'agent' resolves to grok ($RESOLVED_AGENT), not Cursor -- run aitools (puts ~/.local/bin before ~/.grok/bin)" "Run aitools so ~/.local/bin precedes ~/.grok/bin on PATH" ;;
    esac
fi

# --- 3. cli-config.json (retired, GB-19) ---
# The file is no longer managed. Grok Build reads ~/.grok/config.toml (step 6).
# Nothing is written, backed up or recorded.
log "Step 3: ~/.cursor/cli-config.json is no longer managed (Grok Build reads ~/.grok/config.toml) -- left unchanged"

# --- 4. User rules fan-out: ~/.aitools/rules -> ~/.cursor/rules ---
# Cursor (IDE and CLI) loads <dir>/.cursor/rules/**/*.mdc for the workspace and
# every ancestor directory, so ~/.cursor/rules reaches every workspace under
# $HOME. Plain .md files are ignored there, and a .mdc needs a leading ---
# frontmatter block, so each Claude Code .md rule is converted
# (cursor_rule_from_md). Adopt is not offered (ADOPT_PATH ""): ~/.aitools/rules
# is the harness copy, not the repo source, and the deployed file is a
# converted form of it. Cursor gets every harness rule in ~/.aitools/rules
# (staged from aitools shared/rules/) except the ones the rules manifest
# (deploy-harness, PR #100 contract) retires, as setup-user-claude fans them
# out to Claude Code. The .mdc of a retired rule is removed when the fan-out
# created it.
# Parity: step 4 in setup-user-cursor.ps1.

log "Step 4: Cursor user rules"

HARNESS_RULES_DIR="$HOME/.aitools/rules"
CURSOR_RULES_DIR="$CURSOR_DIR/rules"

# Print the Cursor .mdc form of the Claude Code rule file $1 on stdout.
#   - No frontmatter: "alwaysApply: true" is added (always loaded, as in Claude Code).
#   - A top-level "paths:" key (Claude Code path scoping: a block list, a list at
#     column 0, one value, or a [a, b] flow list) becomes a "globs:" block list,
#     one "  - " item per pattern (Cursor splits an inline value on commas and
#     reads only indented items). Each relative pattern is anchored as
#     "**/<pattern>": Cursor matches a user rule's glob against the file path
#     relative to the directory that owns .cursor/rules ($HOME), and Claude Code
#     paths are project-relative. Absolute and "**/" patterns are kept.
#     "alwaysApply: false" is added unless the frontmatter sets alwaysApply.
#   - Every other frontmatter line and the body are kept; CRLF becomes LF and a
#     UTF-8 BOM is dropped.
#   - With a rule name $2, the line after the frontmatter is the aitools-fanout
#     marker (CURSOR_FANOUT_MARKER + name): it tells a file this fan-out created
#     from a user's own .mdc, so pruning never removes the user's file.
#     Parity: ConvertTo-CursorRule in setup-user-cursor.ps1.
CURSOR_FANOUT_MARKER="<!-- aitools-fanout: generated by setup-user-cursor from ~/.aitools/rules/"
cursor_rule_from_md() {
    perl -e '
        my $name = defined $ARGV[0] ? $ARGV[0] : "";
        my $mark = $name eq "" ? "" : "$ARGV[1]$name; edit that rule, not this file -->\n";
        sub anchor {
            my $g = shift;
            $g =~ s/\A\s+//; $g =~ s/\s+\z//;
            if ($g =~ /\A"(.*)"\z/) { $g = $1 } elsif ($g =~ /\A\x27(.*)\x27\z/) { $g = $1 }
            return "" if $g eq "";
            return $g if $g eq "**" || $g =~ m{\A(?:/|\*\*/|[A-Za-z]:[\\/]|\\\\)};
            $g =~ s{\A\./}{};
            return "**/$g";
        }
        sub flow_items {
            my ($v, $depth, $cur, @items) = (shift, 0, "");
            for my $c (split //, $v) {
                if ($c eq "{") { $depth++ } elsif ($c eq "}" && $depth > 0) { $depth-- }
                if ($c eq "," && $depth == 0) { push @items, $cur; $cur = ""; next }
                $cur .= $c;
            }
            push @items, $cur;
            return @items;
        }
        local $/; my $t = <STDIN>; $t = "" unless defined $t;
        $t =~ s/\A\xEF\xBB\xBF//; $t =~ s/\r\n/\n/g;
        if ($t =~ /\A---[ \t]*\n(?:(.*?)\n)?---[ \t]*(?:\n|\z)(.*)\z/s) {
            my ($fm, $body) = (defined $1 ? $1 : "", $2);
            my (@out, $always, $globs, $in_paths);
            for my $line (split /\n/, $fm, -1) {
                if ($line =~ /^paths:[ \t]*(.*?)[ \t]*$/) {
                    my $v = $1; my @items;
                    if ($v =~ /\A\[(.*)\]\z/) { @items = flow_items($1) } elsif ($v ne "") { @items = ($v) }
                    push @out, "globs:"; $in_paths = 1;
                    for my $i (@items) { my $g = anchor($i); if ($g ne "") { push @out, "  - $g"; $globs = 1 } }
                    next;
                }
                next if $in_paths && $line =~ /^\s*#/;   # YAML comment inside the list
                if ($in_paths && $line =~ /^\s*-\s+(.*)$/) {
                    my $g = anchor($1); if ($g ne "") { push @out, "  - $g"; $globs = 1 }
                    next;
                }
                $in_paths = 0;
                $always = 1 if $line =~ /^alwaysApply:/;
                $globs = 1 if $line =~ /^globs:/;
                push @out, $line;
            }
            push @out, ($globs ? "alwaysApply: false" : "alwaysApply: true") unless $always;
            print "---\n", join("\n", @out), "\n---\n", $mark, $body;
        } else {
            print "---\nalwaysApply: true\n---\n", $mark, $t;
        }
    ' "${2:-}" "$CURSOR_FANOUT_MARKER" < "$1"
}

# Exit 0 when the .mdc $1 was created by this fan-out: the line right after its
# frontmatter starts with CURSOR_FANOUT_MARKER. Exit 1 when it was not, any
# other code when $1 cannot be read. Parity: Test-CursorFanoutRule in setup-user-cursor.ps1.
cursor_rule_is_fanout() {
    perl -e '
        my ($f, $mark) = @ARGV;
        open my $fh, "<:raw", $f or die "cannot read $f: $!\n";
        local $/; my $t = <$fh>; close $fh; $t = "" unless defined $t;
        $t =~ s/\A\xEF\xBB\xBF//; $t =~ s/\r\n/\n/g;
        # Frontmatter lines may not be "---": the marker must follow the FIRST closing ---
        exit(($t =~ /\A---[ \t]*\n(?:(?!---[ \t]*\n)[^\n]*\n)*---[ \t]*\n\Q$mark\E/) ? 0 : 1);
    ' "$1" "$CURSOR_FANOUT_MARKER"
}

# The rules manifest (deploy-harness section 5b, PR #100 contract) is read with
# the lib's read_rules_manifest (lines "rule<TAB><name><TAB><source>",
# "invalid<TAB>...", or "header-bad"; exit non-zero when it cannot be read);
# names are filtered with rule_name_kind and compared with lower_name / in_list
# (aitools-lib.sh; FAN-PLAN F1).

# Check a converted .mdc ($1) the way Cursor parses it: Cursor splits the whole
# file on "---" and takes the first non-empty piece as the frontmatter, so a
# "---" inside a frontmatter value moves the rest of it into the body. The
# converter always writes alwaysApply, so a parsed frontmatter without it means
# Cursor would misread the rule. Prints a reason, or nothing when the file is fine.
# Parity: Test-CursorRuleParse in setup-user-cursor.ps1.
cursor_rule_check() {
    perl -e '
        local $/; my $t = <STDIN>; $t = "" unless defined $t;
        $t =~ s/\A\s+//;
        exit 0 unless $t =~ /\A---/;   # no frontmatter: already an error in the caller
        my @p = grep { length } split /---/, $t, -1;
        my $fm = @p ? $p[0] : "";
        print "Cursor would not see alwaysApply in its frontmatter (a --- inside a frontmatter value?)" unless $fm =~ /^alwaysApply:/m;
    ' < "$1"
}

RULES_MANIFEST="$HARNESS_RULES_DIR/.aitools-rules-manifest"
USER_PREFS_SRC="$HOME/.aitools/instructions/USER.md"
TAB=$(printf '\t')
CURSOR_INSTALLED=false
if [ -d "$CURSOR_DIR" ]; then
    CURSOR_INSTALLED=true
fi

# --- 4a. Safe one-time cleanup of zombie ~/.cursor/AGENTS.md relay section ---
# Runs only when ~/.cursor exists. Uses one line-anchored regex for both
# detection and stripping: matches line-start "## Agent relay channel" or
# line-start "*Canonical source: `.aitools/channel/relay.md`" (backticked or
# unbackticked). Only when matched: backs up AGENTS.md (verified byte-identical
# copy with collision suffix) and strips from the matched line through EOF
# (deleting the file if empty after stripping). User-owned AGENTS.md without
# line-start relay markers (including mid-line mentions) is left 100% untouched.
if [ "$CURSOR_INSTALLED" = "true" ]; then
    ZOMBIE_AGENTS_MD="$CURSOR_DIR/AGENTS.md"
    if [ -f "$ZOMBIE_AGENTS_MD" ] && [ ! -L "$ZOMBIE_AGENTS_MD" ]; then
        if [ ! -r "$ZOMBIE_AGENTS_MD" ]; then
            write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "cannot read $(display_path "$ZOMBIE_AGENTS_MD"): permission denied"
        else
            z_kept=""
            z_strip_rc=0
            # Exit 0 = relay marker matched (stripped content on stdout),
            # exit 1 = no line-start relay marker (leave file untouched),
            # exit 2 = unreadable file (error on stderr).
            z_kept=$(perl -e '
                use strict; use warnings;
                my $f = shift @ARGV;
                my $fh;
                if (!open $fh, "<:raw", $f) {
                    print STDERR "cannot read $f: $!\n";
                    exit 2;
                }
                local $/; my $t = <$fh>; close $fh; $t = "" unless defined $t;
                $t =~ s/\A\xEF\xBB\xBF//;
                $t =~ s/\r\n/\n/g;
                my $matched = ($t =~ s/^(?:## Agent relay channel\b|\*Canonical source: \x60?\.aitools\/channel\/relay\.md\x60?)[^\n]*(?:\n.*)?\z//ms) ? 1 : 0;
                exit(1) unless $matched;
                $t =~ s/[ \t\n]+\z//s;
                if ($t =~ /\S/) { print $t, "\n"; }
                exit(0);
            ' "$ZOMBIE_AGENTS_MD" 2>&1) || z_strip_rc=$?
            if [ "$z_strip_rc" -eq 1 ]; then
                : # No line-start relay marker -- leave user-owned AGENTS.md 100% untouched
            elif [ "$z_strip_rc" -ne 0 ]; then
                write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "$(error_reason "$z_kept" "$z_strip_rc")"
            elif [ "$DRY_RUN" = "true" ]; then
                if [ -n "$z_kept" ]; then
                    log "[DRY RUN] Would back up and strip Agent relay channel section from $(display_path "$ZOMBIE_AGENTS_MD")"
                else
                    log "[DRY RUN] Would back up and remove zombie $(display_path "$ZOMBIE_AGENTS_MD") (relay-only)"
                fi
            else
                z_ts=$(date -u +%Y-%m-%dT%H%M%SZ)
                z_bak="$ZOMBIE_AGENTS_MD.bak.$z_ts"
                z_bn=1
                while [ -e "$z_bak" ] || [ -L "$z_bak" ]; do
                    z_bn=$((z_bn + 1))
                    z_bak="$ZOMBIE_AGENTS_MD.bak.${z_ts}-${z_bn}"
                done
                z_bak_rc=0
                z_bak_out=$(cp "$ZOMBIE_AGENTS_MD" "$z_bak" 2>&1) || z_bak_rc=$?
                if [ "$z_bak_rc" -ne 0 ]; then
                    write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "backup failed: $(error_reason "$z_bak_out" "$z_bak_rc")"
                elif [ ! -f "$z_bak" ] || ! cmp -s "$ZOMBIE_AGENTS_MD" "$z_bak"; then
                    write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "backup failed: $(display_path "$z_bak") missing or different after copy"
                else
                    log "Backed up $(display_path "$ZOMBIE_AGENTS_MD")"
                    if [ -z "$z_kept" ]; then
                        z_rm_rc=0
                        z_rm_out=$(rm -f "$ZOMBIE_AGENTS_MD" 2>&1) || z_rm_rc=$?
                        if [ "$z_rm_rc" -ne 0 ] || [ -e "$ZOMBIE_AGENTS_MD" ]; then
                            write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "$(error_reason "${z_rm_out:-still present after rm}" "${z_rm_rc:-1}")"
                        else
                            log "Removed zombie $(display_path "$ZOMBIE_AGENTS_MD") (relay-only; backup kept)"
                        fi
                    else
                        z_tmp_rc=0
                        z_tmp=$(mktemp "$CURSOR_DIR/.agents-strip.XXXXXX" 2>&1) || z_tmp_rc=$?
                        if [ "$z_tmp_rc" -ne 0 ]; then
                            write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "cannot create temp file: $(error_reason "$z_tmp" "$z_tmp_rc")"
                        else
                            z_wr_rc=0
                            z_wr_out=$(printf '%s\n' "$z_kept" > "$z_tmp" 2>&1) || z_wr_rc=$?
                            if [ "$z_wr_rc" -ne 0 ]; then
                                rm -f "$z_tmp"
                                write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "cannot write stripped file: $(error_reason "$z_wr_out" "$z_wr_rc")"
                            else
                                z_mv_rc=0
                                z_mv_out=$(mv -f "$z_tmp" "$ZOMBIE_AGENTS_MD" 2>&1) || z_mv_rc=$?
                                if [ "$z_mv_rc" -ne 0 ]; then
                                    rm -f "$z_tmp"
                                    write_error "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "cannot replace file: $(error_reason "$z_mv_out" "$z_mv_rc")"
                                else
                                    log "Stripped Agent relay channel section from $(display_path "$ZOMBIE_AGENTS_MD") (backup kept)"
                                fi
                            fi
                        fi
                    fi
                fi
            fi
        fi
    fi
fi

HAS_USER_PREFS=false
if [ "$CURSOR_INSTALLED" = "true" ] && [ -f "$USER_PREFS_SRC" ]; then
    HAS_USER_PREFS=true
fi

RULES_GO=false
HAS_HARNESS_RULES=false
if [ "$CURSOR_INSTALLED" != "true" ]; then
    log "$(display_path "$CURSOR_DIR") not found -- skipping"
    write_summary OK "cursor rules" "n/a (not installed)"
elif [ ! -d "$HARNESS_RULES_DIR" ]; then
    if [ "$HAS_USER_PREFS" = "true" ]; then
        log "No harness rules at $(display_path "$HARNESS_RULES_DIR") -- deploying user-preferences.mdc only"
        RULES_GO=true
    else
        log "No harness rules at $(display_path "$HARNESS_RULES_DIR") (deploy-harness has not run) -- skipping"
        write_summary OK "cursor rules" "n/a (no harness rules)"
    fi
elif [ ! -r "$HARNESS_RULES_DIR" ] || [ ! -x "$HARNESS_RULES_DIR" ]; then
    write_error "cursor rules" "cannot read harness rules" "permission denied: $(display_path "$HARNESS_RULES_DIR")"
else
    HAS_HARNESS_RULES=true
    RULES_GO=true
fi

# Rules manifest: the retired names (pruned) and the names Cursor expects.
# Without one (deploy-harness before PR #100) every rule is fanned out and none
# is removed, as setup-user-claude does (FAN-PLAN Q3).
MANIFEST_FAILED=false   # unreadable: one error, and a failed tracker item
LISTED_NAMES=""     # manifest names not retired, one per line
RETIRED_NAMES=""    # "<name><TAB>retired" for each retired name
RETIRED_LC=""       # retired names, lower-cased
# Invalid manifest lines or a listed rule with no file: one ACTION row (as the
# skills fan-out writes for its manifest)
RULES_NEED_REBUILD=false
RULES_REBUILD_HINT="Run aitools to rebuild ~/.aitools/rules and its manifest"
if [ "$RULES_GO" = "true" ] && [ "$HAS_HARNESS_RULES" = "true" ]; then
    # Absent only when nothing is at the path: a directory or a dangling
    # link there goes to the reader, which reports it as unreadable
    if [ ! -e "$RULES_MANIFEST" ] && [ ! -L "$RULES_MANIFEST" ]; then
        log "No rules manifest at $(display_path "$RULES_MANIFEST") -- every rule fanned out, none removed"
    else
        manifest_out=""
        manifest_rc=0
        manifest_out=$(read_rules_manifest "$RULES_MANIFEST" 2>&1) || manifest_rc=$?
        if [ "$manifest_rc" -ne 0 ]; then
            write_error "cursor rules" "cannot read rules manifest" "$(error_reason "$manifest_out" "$manifest_rc")"
            log "every rule fanned out, none removed"
            MANIFEST_FAILED=true
        elif [ "$manifest_out" = "header-bad" ]; then
            log_detail "rules manifest $(display_path "$RULES_MANIFEST"): the first line is not \"$RULES_MANIFEST_HEADER\""
            write_action "cursor rules" "bad rules manifest header -- run: aitools (every rule fanned out, none removed)" "$RULES_REBUILD_HINT"
        else
            while IFS= read -r m_line; do
                [ -n "$m_line" ] || continue
                case "$m_line" in
                    "invalid$TAB"*)
                        RULES_NEED_REBUILD=true
                        write_warn "cursor rules" "rules manifest line ignored: ${m_line#invalid"$TAB"} -- run: aitools" ;;
                    "rule$TAB"*)
                        m_rest="${m_line#rule"$TAB"}"
                        m_name="${m_rest%%"$TAB"*}"
                        m_src="${m_rest#*"$TAB"}"
                        if [ "$m_src" = "retired" ]; then
                            RETIRED_NAMES="${RETIRED_NAMES}${m_name}${TAB}${m_src}
"
                            RETIRED_LC="${RETIRED_LC}$(lower_name "$m_name")
"
                        else
                            LISTED_NAMES="${LISTED_NAMES}${m_name}
"
                        fi ;;
                esac
            done <<< "$manifest_out"
        fi
    fi
fi

# Source files: every *.md in ~/.aitools/rules (flat, the deploy-harness
# contract) that the manifest does not retire. The glob skips hidden files.
RULE_SOURCES=""   # paths, one per line
RULE_BROKEN=""    # dangling symlinks: reported as failed in the deploy loop
FOUND_LC=""       # rule names found in the directory, lower-cased
if [ "$RULES_GO" = "true" ]; then
    if [ "$HAS_HARNESS_RULES" = "true" ]; then
    for rule_src in "$HARNESS_RULES_DIR"/*; do
        if [ ! -e "$rule_src" ] && [ ! -L "$rule_src" ]; then
            continue   # the unexpanded glob of an empty directory
        fi
        rule_base=$(basename "$rule_src")
        # Contract (S3-Harness correction): only *.md rules; *.bak.* are the
        # backups deploy_managed_file leaves next to updated harness files.
        # Case-insensitive (commander decision 2026-10-22).
        case "$(rule_name_kind "$rule_base")" in
            rule) ;;
            backup|hidden) continue ;;
            *) log "Ignoring non-rule file in harness rules: $rule_base (only *.md is fanned out)"
               continue ;;
        esac
        rule_lc=$(lower_name "$rule_base")
        if in_list "$rule_lc" "$RETIRED_LC"; then
            log "Not fanned out: $rule_base (retired in the rules manifest)"
            continue
        fi
        FOUND_LC="${FOUND_LC}${rule_lc}
"
        if [ -L "$rule_src" ] && [ ! -e "$rule_src" ]; then
            RULE_BROKEN="${RULE_BROKEN}${rule_base}
"
            continue
        fi
        if [ ! -f "$rule_src" ]; then
            log "Ignoring non-file in harness rules: $rule_base"
            continue
        fi
        RULE_SOURCES="${RULE_SOURCES}${rule_src}
"
    done

    # Deploy in ordinal (byte) order, the order the .ps1 uses (CompareOrdinal).
    # The glob sorts by the locale's collation (LC_COLLATE): a.md before A.md
    # under en_US, after it under C. Of two case-only duplicates the first is
    # deployed and the second fails, so bash and pwsh deployed different files
    # whenever the locales disagreed (ubuntu-24.04 image 20261025.353.1).
    if [ -n "$RULE_SOURCES" ]; then
        if sort_out=$(printf '%s' "$RULE_SOURCES" | LC_ALL=C sort); then
            RULE_SOURCES="${sort_out}
"
        else
            write_warn "cursor rules" "could not sort the harness rules (sort failed): deploying them in directory order"
        fi
    fi
    if [ -n "$RULE_BROKEN" ]; then
        if sort_out=$(printf '%s' "$RULE_BROKEN" | LC_ALL=C sort); then
            RULE_BROKEN="${sort_out}
"
        else
            write_warn "cursor rules" "could not sort the dangling harness rules (sort failed): reporting them in directory order"
        fi
    fi

    # A rule the manifest lists (not retired) with no file: nothing to fan out
    while IFS= read -r m_name; do
        [ -n "$m_name" ] || continue
        if ! in_list "$(lower_name "$m_name")" "$FOUND_LC"; then
            RULES_NEED_REBUILD=true
            write_warn "cursor rules" "not fanned out: $m_name is in the rules manifest but not in $(display_path "$HARNESS_RULES_DIR") -- run: aitools"
        fi
    done <<< "$LISTED_NAMES"
    if [ "$RULES_NEED_REBUILD" = "true" ]; then
        write_summary ACTION "" "$RULES_REBUILD_HINT"
    fi
    fi  # HAS_HARNESS_RULES

    if [ -z "$RULE_SOURCES" ] && [ -z "$RULE_BROKEN" ] && [ -z "$RETIRED_NAMES" ] && [ "$HAS_USER_PREFS" != "true" ]; then
        log "No rules in $(display_path "$HARNESS_RULES_DIR") -- skipping"
        # An unreadable manifest already recorded this tool's error
        if [ "$MANIFEST_FAILED" != "true" ]; then
            write_summary OK "cursor rules" "n/a (no harness rules)"
        fi
        RULES_GO=false
    elif [ "$DRY_RUN" = "true" ]; then
        # The dry run previews the error the real run reports: something that
        # is not a directory where ~/.cursor/rules goes
        if { [ -e "$CURSOR_RULES_DIR" ] || [ -L "$CURSOR_RULES_DIR" ]; } && [ ! -d "$CURSOR_RULES_DIR" ]; then
            write_error "cursor rules" "cannot create rules dir" "$(display_path "$CURSOR_RULES_DIR") is not a directory (dry run)"
            RULES_GO=false
        fi
    else
        backup_dir "$CURSOR_RULES_DIR"
        # stderr captured: mkdir's message is the reason (not printed raw)
        mkdir_out=""
        mkdir_rc=0
        mkdir_out=$(mkdir -p "$CURSOR_RULES_DIR" 2>&1) || mkdir_rc=$?
        if [ "$mkdir_rc" -ne 0 ] || [ ! -d "$CURSOR_RULES_DIR" ]; then
            write_error "cursor rules" "cannot create rules dir" "$(error_reason "${mkdir_out:-$(display_path "$CURSOR_RULES_DIR") is not a directory}" "$mkdir_rc")"
            RULES_GO=false
        fi
    fi
fi

if [ "$RULES_GO" = "true" ]; then
    deploy_tracker_init
    ERRORS_BEFORE_CURSOR_RULES=$ERRORS
    if [ "$MANIFEST_FAILED" = "true" ]; then
        deploy_tracker_record "failed" "cursor rules" ".aitools-rules-manifest"
    fi
    # Each failed item below is one error record (write_error "cursor rules"
    # "failed: <item>" <cause>) and one tracker DETAIL item; the tracker's OK
    # status counts them, with no aggregate error record (logging.md 8.3)
    while IFS= read -r broken_name; do
        [ -n "$broken_name" ] || continue
        write_error "cursor rules" "failed: $broken_name" "dangling symlink in $(display_path "$HARNESS_RULES_DIR")"
        deploy_tracker_record "failed" "cursor rules" "$broken_name"
    done <<< "$RULE_BROKEN"

    # Deploy loop. The list is read on fd 3: stdin stays the terminal, so the
    # review menu can prompt (a loop fed on stdin never prompts: tty_interactive
    # tests [ -t 0 ]). [x]abort exits 2 from the library here: no "cursor rules"
    # row is written, and the calling installer or aitools loop records
    # "script failed (exit 2)".
    # A temp file for the stderr of the converter and the parse check (their
    # stdout is data); removed after the fan-out. Without one, a failure's
    # reason falls back to the exit code.
    RULES_ERR_FILE=""
    RULES_ERR_FILE=$(mktemp) || RULES_ERR_FILE=""
    # Newline-separated name lists (bash 3.2: no associative arrays)
    RULE_DESTS=""       # deployed names
    RULE_DESTS_LC=""    # the same, lower-cased (duplicate and preserved checks)
    while IFS= read -r rule_src <&3; do
        [ -n "$rule_src" ] || continue
        rule_base=$(basename "$rule_src")
        # rule_name_kind matched *.md case-insensitively: drop the last 3 characters
        dest_name="${rule_base%.[mM][dD]}.mdc"

        # Two sources mapping to one target (names that differ only in case,
        # possible on a case-sensitive file system): the first wins
        dest_lc=$(lower_name "$dest_name")
        if in_list "$dest_lc" "$RULE_DESTS_LC"; then
            write_error "cursor rules" "failed: $rule_base" "$dest_name was already deployed from a harness rule whose name differs only in case"
            deploy_tracker_record "failed" "cursor rules" "$rule_base"
            continue
        fi
        RULE_DESTS="${RULE_DESTS}${dest_name}
"
        RULE_DESTS_LC="${RULE_DESTS_LC}${dest_lc}
"

        # The converter reads the file through a shell redirect, whose failure
        # reason would reach only the console: check readability first
        if [ ! -r "$rule_src" ]; then
            write_error "cursor rules" "failed: $rule_base" "cannot read $(display_path "$rule_src"): permission denied"
            deploy_tracker_record "failed" "cursor rules" "$dest_name"
            continue
        fi
        # The converter's stderr goes to a temp file (its stdout is the .mdc):
        # on failure it is the reason
        rule_content=""
        conv_rc=0
        rule_content=$(cursor_rule_from_md "$rule_src" "$rule_base" 2>"${RULES_ERR_FILE:-/dev/null}") || conv_rc=$?
        if [ "$conv_rc" -ne 0 ]; then
            conv_msg=""
            if [ -n "$RULES_ERR_FILE" ]; then conv_msg=$(<"$RULES_ERR_FILE"); fi
            write_error "cursor rules" "failed: $rule_base" "$(error_reason "$conv_msg" "$conv_rc")"
            deploy_tracker_record "failed" "cursor rules" "$dest_name"
            continue
        fi
        if [ -z "$rule_content" ]; then
            write_error "cursor rules" "failed: $rule_base" "empty after conversion (nothing written)"
            deploy_tracker_record "failed" "cursor rules" "$dest_name"
            continue
        fi

        deploy_managed_file "$rule_content" "$CURSOR_RULES_DIR/$dest_name" "cursor rules" "$dest_name" ""
        case "$MANAGED_FILE_RESULT" in
            created|updated|verified|skipped|failed)
                # The library wrote (or left) LOCAL and recorded a failed or
                # skipped file once; the tracker counts every outcome.
                ;;
            "accept & adopt")
                # Not reachable: adopt is not offered without an adopt target
                write_error "cursor rules" "failed: $dest_name" "unexpected accept & adopt (no adopt target)" ;;
            *)
                write_error "cursor rules" "failed: $dest_name" "unexpected deploy result: $MANAGED_FILE_RESULT"
                MANAGED_FILE_RESULT="failed" ;;
        esac
        deploy_tracker_record "$MANAGED_FILE_RESULT" "cursor rules" "$dest_name"
    done 3<<< "$RULE_SOURCES"

    # RFI e7bd-16: deploy ~/.aitools/instructions/USER.md -> ~/.cursor/rules/user-preferences.mdc
    # (alwaysApply: true) so Cursor receives user-level preferences alongside harness rules.
    if [ "$HAS_USER_PREFS" = "true" ]; then
        pref_dest="user-preferences.mdc"
        pref_lc="user-preferences.mdc"
        if in_list "$pref_lc" "$RULE_DESTS_LC"; then
            write_error "cursor rules" "failed: USER.md" "$pref_dest was already deployed from a harness rule"
            deploy_tracker_record "failed" "cursor rules" "USER.md"
        else
            RULE_DESTS="${RULE_DESTS}${pref_dest}
"
            RULE_DESTS_LC="${RULE_DESTS_LC}${pref_lc}
"
            if [ ! -r "$USER_PREFS_SRC" ]; then
                write_error "cursor rules" "failed: USER.md" "cannot read $(display_path "$USER_PREFS_SRC"): permission denied"
                deploy_tracker_record "failed" "cursor rules" "$pref_dest"
            else
                pref_content=""
                pref_rc=0
                pref_content=$(cursor_rule_from_md "$USER_PREFS_SRC" "" 2>"${RULES_ERR_FILE:-/dev/null}") || pref_rc=$?
                if [ "$pref_rc" -ne 0 ]; then
                    pref_msg=""
                    if [ -n "$RULES_ERR_FILE" ]; then pref_msg=$(<"$RULES_ERR_FILE"); fi
                    write_error "cursor rules" "failed: USER.md" "$(error_reason "$pref_msg" "$pref_rc")"
                    deploy_tracker_record "failed" "cursor rules" "$pref_dest"
                elif [ -z "$pref_content" ]; then
                    write_error "cursor rules" "failed: USER.md" "empty after conversion (nothing written)"
                    deploy_tracker_record "failed" "cursor rules" "$pref_dest"
                else
                    deploy_managed_file "$pref_content" "$CURSOR_RULES_DIR/$pref_dest" "cursor rules" "$pref_dest" ""
                    case "$MANAGED_FILE_RESULT" in
                        created|updated|verified|skipped|failed) ;;
                        "accept & adopt")
                            write_error "cursor rules" "failed: $pref_dest" "unexpected accept & adopt (no adopt target)"
                            MANAGED_FILE_RESULT="failed" ;;
                        *)
                            write_error "cursor rules" "failed: $pref_dest" "unexpected deploy result: $MANAGED_FILE_RESULT"
                            MANAGED_FILE_RESULT="failed" ;;
                    esac
                    deploy_tracker_record "$MANAGED_FILE_RESULT" "cursor rules" "$pref_dest"
                fi
            fi
        fi
    fi

    # Prune: a retired rule must not stay loaded in Cursor. Its .mdc is removed
    # (backup kept) only when this fan-out created it: the aitools-fanout
    # marker, or, for a file deployed before the marker existed (PR #87), the
    # same content as the conversion of the harness copy or of a backup
    # deploy-harness left beside it. Any other file of that name may be the
    # user's own: kept, with a warning.
    RM_KEPT=""   # retired names kept because the fan-out did not create them
    while IFS= read -r rm_line; do
        [ -n "$rm_line" ] || continue
        rm_name="${rm_line%%"$TAB"*}"
        rm_dest="${rm_name%.[mM][dD]}.mdc"
        # Deployed this run from a rule whose name differs only in case
        if in_list "$(lower_name "$rm_dest")" "$RULE_DESTS_LC"; then continue; fi
        # The .mdc in ~/.cursor/rules, found case-insensitively (a case-sensitive
        # file system may hold Gone.mdc for the manifest's gone.md), reported
        # under its on-disk name; as setup-user-claude's retired prune
        rm_lc=$(lower_name "$rm_dest")
        rm_path=""
        for rm_existing in "$CURSOR_RULES_DIR"/*; do
            [ -f "$rm_existing" ] || continue
            if [ "$(lower_name "$(basename "$rm_existing")")" = "$rm_lc" ]; then
                rm_path="$rm_existing"
                break
            fi
        done
        [ -n "$rm_path" ] || continue
        rm_dest=$(basename "$rm_path")
        rm_why=""
        rm_rc=0
        # stderr captured (the check prints nothing on stdout): its message is
        # the reason when the file cannot be read
        rm_err=$(cursor_rule_is_fanout "$rm_path" 2>&1) || rm_rc=$?
        if [ "$rm_rc" -eq 0 ]; then
            rm_why="aitools-fanout marker"
        elif [ "$rm_rc" -ne 1 ]; then
            write_error "cursor rules" "retired rule $rm_dest not removed" "$(error_reason "$rm_err" "$rm_rc")"
            deploy_tracker_record "failed" "cursor rules" "$rm_dest"
            continue
        else
            # No marker (a PR #87 file): compare with the conversion of the
            # harness copy and of each backup deploy-harness left beside it
            # (it backs a rule up when it updates or retires it), so a rule
            # edited or retired since the #87 run is still recognised.
            # 2>&1: cat writes nothing to stderr when it succeeds.
            rm_current=""
            rm_rc=0
            rm_current=$(cat "$rm_path" 2>&1) || rm_rc=$?
            if [ "$rm_rc" -ne 0 ]; then
                write_error "cursor rules" "retired rule $rm_dest not removed" "$(error_reason "$rm_current" "$rm_rc")"
                deploy_tracker_record "failed" "cursor rules" "$rm_dest"
                continue
            fi
            for rm_cand in "$HARNESS_RULES_DIR/$rm_name" "$HARNESS_RULES_DIR/$rm_name".bak.*; do
                [ -f "$rm_cand" ] || continue
                rm_legacy=""
                if rm_legacy=$(cursor_rule_from_md "$rm_cand") \
                    && [ -n "$rm_legacy" ] && [ "$rm_legacy" = "$rm_current" ]; then
                    rm_why="same content as the conversion of $(basename "$rm_cand")"
                    break
                fi
            done
        fi
        if [ -z "$rm_why" ]; then
            # Kept (it may be the user's own file), but Cursor still loads it
            write_warn "cursor rules" "kept $rm_dest: the rules manifest retires $rm_name, but the fan-out did not create it -- delete it if it is an old fan-out copy"
            RM_KEPT="${RM_KEPT:+$RM_KEPT, }$rm_dest"
            continue
        fi
        if [ "$DRY_RUN" = "true" ]; then
            log "[DRY RUN] Would back up and remove $rm_dest (retired rule; $rm_why)"
            continue
        fi
        # The file is removed only with a backup, so this script makes its own
        # copy (not backup_file, which warns and proceeds): one failure is one
        # error (the G3 rule for retired-rule backups). Belt and braces: the
        # copy must exist and hold the same text (a copy that reports success
        # without writing must not lose the file).
        rm_bak="$rm_path.bak.$(date -u +%Y-%m-%dT%H%M%SZ)"
        rm_rc=0
        rm_out=$(cp "$rm_path" "$rm_bak" 2>&1) || rm_rc=$?
        if [ "$rm_rc" -ne 0 ]; then
            write_error "cursor rules" "retired rule $rm_dest not removed" "backup failed: $(error_reason "$rm_out" "$rm_rc")"
            deploy_tracker_record "failed" "cursor rules" "$rm_dest"
            continue
        fi
        if [ ! -f "$rm_bak" ] || ! fanout_text_equal "$rm_path" "$rm_bak"; then
            write_error "cursor rules" "retired rule $rm_dest not removed" "backup failed: $(display_path "$rm_bak") missing or different after the copy"
            deploy_tracker_record "failed" "cursor rules" "$rm_dest"
            continue
        fi
        log "Backed up $(display_path "$rm_path")"
        # stderr captured: rm's message is the reason (not printed raw)
        rm_out=""
        rm_rc=0
        rm_out=$(rm -f "$rm_path" 2>&1) || rm_rc=$?
        if [ "$rm_rc" -ne 0 ]; then
            write_error "cursor rules" "cannot remove retired rule $rm_dest" "$(error_reason "$rm_out" "$rm_rc")"
            deploy_tracker_record "failed" "cursor rules" "$rm_dest"
            continue
        fi
        if [ -e "$rm_path" ] || [ -L "$rm_path" ]; then
            write_error "cursor rules" "cannot remove retired rule $rm_dest" "still present after rm"
            deploy_tracker_record "failed" "cursor rules" "$rm_dest"
            continue
        fi
        log "Removed $rm_dest (retired rule; $rm_why; backup kept)"
        deploy_tracker_record "removed" "cursor rules" "$rm_dest"
    done <<< "$RETIRED_NAMES"
    if [ -n "$RM_KEPT" ]; then
        write_summary ACTION "" "Cursor still loads retired rules in ~/.cursor/rules: $RM_KEPT -- delete them unless you wrote them"
    fi

    if [ "$DRY_RUN" = "true" ]; then
        # Each error of the fan-out already recorded its own error record
        write_summary OK "cursor rules" "dry run (no files written)"
    else
        # Preserved: files in ~/.cursor/rules not produced from ~/.aitools/rules
        # Ordinal order, as the .ps1 (see the RULE_SOURCES sort above)
        preserved_list=""
        for existing in "$CURSOR_RULES_DIR"/*; do
            [ -f "$existing" ] || continue
            preserved_list="${preserved_list}${existing}
"
        done
        if [ -n "$preserved_list" ]; then
            if sort_out=$(printf '%s' "$preserved_list" | LC_ALL=C sort); then
                preserved_list="$sort_out"
            else
                write_warn "cursor rules" "could not sort $(display_path "$CURSOR_RULES_DIR") (sort failed): preserved rules reported in directory order"
            fi
        fi
        while IFS= read -r existing <&3; do
            [ -n "$existing" ] || continue
            exist_name=$(basename "$existing")
            case "$exist_name" in *.bak.*) continue ;; esac
            if ! in_list "$(lower_name "$exist_name")" "$RULE_DESTS_LC"; then
                log "Preserved unmanaged rule: $exist_name"
                deploy_tracker_record "preserved" "cursor rules" "$exist_name"
            fi
        done 3<<< "$preserved_list"

        # Post-write validation: non-empty, and a .mdc starts with frontmatter
        while IFS= read -r dest_name; do
            [ -n "$dest_name" ] || continue
            dest_path="$CURSOR_RULES_DIR/$dest_name"
            [ -f "$dest_path" ] || continue
            if [ ! -s "$dest_path" ]; then
                write_error "cursor rules" "validation failed: $dest_name" "empty after deploy"
                continue
            fi
            first_line=""
            # read fails on a last line without a newline; first_line is still set and checked below
            IFS= read -r first_line < "$dest_path" || true
            case "$first_line" in
                ---*) ;;
                *) write_error "cursor rules" "validation failed: $dest_name" "no frontmatter (Cursor skips it)" ;;
            esac
        done <<< "$RULE_DESTS"

        # Check each deployed rule as Cursor parses it (warn: the rule is
        # deployed but Cursor would misread its frontmatter). The check's
        # stderr goes to the temp file (its stdout is the problem text).
        while IFS= read -r dest_name; do
            [ -n "$dest_name" ] || continue
            dest_path="$CURSOR_RULES_DIR/$dest_name"
            [ -s "$dest_path" ] || continue
            chk_rc=0
            parse_problem=$(cursor_rule_check "$dest_path" 2>"${RULES_ERR_FILE:-/dev/null}") || chk_rc=$?
            if [ "$chk_rc" -ne 0 ]; then
                chk_msg=""
                if [ -n "$RULES_ERR_FILE" ]; then chk_msg=$(<"$RULES_ERR_FILE"); fi
                write_error "cursor rules" "validation failed: $dest_name" "$(error_reason "$chk_msg" "$chk_rc")"
            elif [ -n "$parse_problem" ]; then
                log_detail "$dest_name: $parse_problem"
                write_action "cursor rules" "$dest_name: Cursor would misread its frontmatter -- fix the source rule" "Fix the frontmatter of ${dest_name%.mdc}.md in its harness source (a --- inside a frontmatter value)"
            fi
        done <<< "$RULE_DESTS"

        # The tracker writes the OK status (its counts include "N failed";
        # with only retired names, none of them here, its own text "n/a
        # (nothing to deploy)", as the skills fan-out writes); every failure,
        # validation included, is already its own error record
        deploy_tracker_summary "cursor rules"
        if [ "$_DT_FAILED" -eq 0 ] && [ "$ERRORS" -eq "$ERRORS_BEFORE_CURSOR_RULES" ]; then
            log_ok "Cursor rules: $DEPLOY_TRACKER_TEXT, $_DT_PRESERVED preserved in $(display_path "$CURSOR_RULES_DIR")"
        else
            log "Cursor rules: $DEPLOY_TRACKER_TEXT, $_DT_PRESERVED preserved in $(display_path "$CURSOR_RULES_DIR")"
        fi
    fi
    if [ -n "$RULES_ERR_FILE" ]; then rm -f "$RULES_ERR_FILE"; fi
fi

# --- 5. User skills fan-out: ~/.aitools/skills -> ~/.cursor/skills ---
# Presence-guarded on ~/.cursor and gated strictly to is_cursor_cloud (RFI e7bd-17):
# on local macOS/Linux, Cursor reads ~/.agents/skills/ (managed by setup-user-agents),
# so ~/.cursor/skills/ is never populated locally. On local, the old aitools
# copies an earlier fan-out left there are duplicates: they are backed up beside
# ~/.cursor/skills and removed (fanout_prune_local_skills, RFI d8de-3); user
# skills, symlinks and copies the user changed stay.
# Parity: step 5 in setup-user-cursor.ps1.

log "Step 5: Cursor user skills"
if [ "$CURSOR_INSTALLED" != "true" ]; then
    log "$(display_path "$CURSOR_DIR") not found -- skipping"
    write_summary OK "cursor skills" "n/a (not installed)"
elif is_cursor_cloud; then
    fanout_harness_skills "cursor skills" "$CURSOR_DIR/skills" "" ""
else
    log "Cursor skills fan-out skipped on $AITOOLS_ENVIRONMENT (Cursor uses ~/.agents/skills)"
    fanout_prune_local_skills "cursor skills" "$CURSOR_DIR/skills"
    write_summary OK "cursor skills" "n/a (uses ~/.agents/skills)"
fi


# --- 6. Grok Build config.toml ---
# Presence-guarded independently on GROK_DIR ($GROK_HOME or ~/.grok): never
# creates ~/.grok when absent. When present, merges managed fleet defaults
# ([compat.cursor] {rules,agents,skills,hooks,mcps} = false) + profile.json
# grok.config via toml_config_merge (aitools-lib.sh).
# Rows use the tool name "grok config". Parity: step 6 in setup-user-cursor.ps1.
log "Step 6: Grok Build config.toml"

if [ -n "${GROK_HOME:-}" ]; then
    GROK_DIR="${GROK_HOME%/}"
else
    GROK_DIR="$HOME/.grok"
fi
GROK_TARGET="$GROK_DIR/config.toml"
GROK_DEFAULTS_JSON='{"compat":{"cursor":{"rules":false,"agents":false,"skills":false,"hooks":false,"mcps":false}}}'

if [ ! -d "$GROK_DIR" ]; then
    log "Grok Build directory $(display_path "$GROK_DIR") not found -- skipping"
    write_summary OK "grok config" "n/a (not installed)"
else
    URP_RC=0
    resolve_user_repo_path || URP_RC=$?
    GROK_PROFILE=""
    case "$URP_RC" in
        0) GROK_PROFILE="$AITLIB_USER_REPO_PATH/profile.json" ;;
        1)
            log "No dotprofile -- applying managed Grok Build fleet defaults to $(display_path "$GROK_TARGET")"
            ;;
        *)
            # rc 3 (or anything else): the library already recorded the resolver
            # error once. This consequence is info, with no row.
            log "Dotprofile unresolved (resolver error above) -- $(display_path "$GROK_TARGET") not merged"
            ;;
    esac

    if [ "$URP_RC" -eq 0 ] || [ "$URP_RC" -eq 1 ]; then
        toml_config_merge "$GROK_PROFILE" "$GROK_TARGET" "$DRY_RUN" "grok.config" "$GROK_DEFAULTS_JSON" "grok config"
        grok_line=""
        while IFS= read -r grok_line; do
            case "$grok_line" in
                "WARN: "*)    write_warn "grok config" "${grok_line#WARN: }" ;;
                "CHANGED: "*)
                    if [ "$TOML_CONFIG_STATUS" = "created" ] || [ "$TOML_CONFIG_STATUS" = "updated" ]; then
                        write_summary DETAIL "grok config" "${grok_line#CHANGED: }"
                    fi
                    ;;
                "ADDED: "*)
                    if [ "$TOML_CONFIG_STATUS" = "created" ] || [ "$TOML_CONFIG_STATUS" = "updated" ]; then
                        write_summary DETAIL "grok config" "${grok_line#ADDED: }"
                    fi
                    ;;
            esac
        done <<< "${TOML_CONFIG_RESULT:-}"
        case "$TOML_CONFIG_STATUS" in
            created)
                if [ "$DRY_RUN" = "true" ]; then
                    log "[DRY RUN] Would create $(display_path "$GROK_TARGET")"
                    write_summary OK "grok config" "dry-run: would create"
                else
                    log_ok "Created: $(display_path "$GROK_TARGET")"
                    write_summary OK "grok config" "created"
                fi
                ;;
            updated)
                if [ "$DRY_RUN" = "true" ]; then
                    log "[DRY RUN] Would update $(display_path "$GROK_TARGET")"
                    write_summary OK "grok config" "dry-run: would update"
                else
                    log_ok "Updated: $(display_path "$GROK_TARGET")"
                    write_summary OK "grok config" "updated"
                fi
                ;;
            unchanged)
                log_ok "Already up to date: $(display_path "$GROK_TARGET")"
                write_summary OK "grok config" "verified"
                ;;
            n/a)
                log "No grok.config in profile: $(display_path "$GROK_TARGET") not merged"
                write_summary OK "grok config" "n/a (no grok.config)"
                ;;
            error-*)
                write_error "grok config" "config.toml not merged" "${TOML_CONFIG_REASON:-unknown error}"
                ;;
            *)
                write_error "grok config" "config.toml not merged" "unexpected status: ${TOML_CONFIG_STATUS:-nothing}"
                ;;
        esac
    fi
fi

# --- END cursor body (extracted by build-deploy) ---

# --- BEGIN exit (extracted by build-deploy) ---
if [ "$ERRORS" -gt 0 ]; then
    log "FAILED with $ERRORS error(s)" "error"
    exit 1
elif [ "$WARNINGS" -gt 0 ]; then
    log "COMPLETED with $WARNINGS warning(s)" "warn"
    exit 0
else
    log "COMPLETED successfully" "ok"
    exit 0
fi
# --- END exit (extracted by build-deploy) ---
