#!/usr/bin/env bash
# test-install-order.sh -- TDD tests for Issue #236:
#   - Phases A-E exact topological ordering & .sh/.ps1 parity in aitools-install.{sh,ps1}
#   - H5 unified deploy_configs / Deploy-Configs order in scripts/aitools and scripts/aitools.ps1
#   - Codex + OpenCode in one install order: setup-user-opencode before setup-user-agents and
#     setup-user-codex once in all four orchestrators; live: setup-codex (16b) then setup-opencode (16c)
#   - H6 POSIX in-session PATH hygiene ($HOME/.local/bin ahead of brew; $HOME/.cargo/bin on PATH)
#   - H7 harness_python / Get-HarnessPython lookup (uv shim first)
#   - Agent Relay Channel retirement (no Step 25, no relay callers or artifacts)
#   - H3 macOS setup-perl.sh checks system perl (>= 5.10) before requiring brew
#   - Preservation of extraction markers and deploy-harness Step 23 exit-2 abort semantics
#
# Platform: macOS/Linux only (Windows twin: tests/install-order/test-install-order.ps1).
# bash 3.2 compatible. Safe to re-run under isolated temp HOME. Exit 1 on failure.
#
# Usage: bash tests/install-order/test-install-order.sh [--help]

set -uo pipefail

# OS guard: macOS/Linux only. BASH_VERSINFO[5] is bash's compiled-in machine
# type (read-only, never taken from the environment).
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/install-order/test-install-order.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/install-order/test-install-order.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    perl -ne 'next if $. == 1; last unless /^#/; s/^# ?//; print' "$0"
    exit 0
fi

SUITE_START=$(date +%s)
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TB="${AITOOLS_TEST_BASH:-bash}"
case "$TB" in
    /*) ;;
    *) TB="$(command -v "$TB")" ;;
esac

PLATFORM="linux"
if [ "$(uname -s)" = "Darwin" ]; then PLATFORM="macos"; fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS=0
FAIL=0
SKIP=0
C=""

check() {
    if eval "$2"; then
        printf 'PASS %s\n' "$1"
        PASS=$((PASS + 1))
    else
        printf 'FAIL %s\n' "$1"
        FAIL=$((FAIL + 1))
        if [ -n "${C:-}" ] && [ -f "$C/out" ]; then
            perl -pe 's/\e\[[0-9;]*m//g; s/^/      | /' "$C/out" | tail -n 25
        fi
    fi
}

skip() {
    printf 'SKIP %s\n' "$1"
    SKIP=$((SKIP + 1))
}

# ---------------------------------------------------------------------------
# 1. Static topological order & .sh/.ps1 parity (Phases A-E)
# ---------------------------------------------------------------------------
C=""

ORDER_CHECK_PL="$TMP_ROOT/check-order.pl"
cat > "$ORDER_CHECK_PL" <<'PERL'
use strict;
use warnings;
my ($path, $kind) = @ARGV;
open my $fh, '<', $path or die "cannot open $path: $!\n";
local $/;
my $t = <$fh>;
close $fh;
$t =~ s/\r//g;

my @expected_steps = (
    'Step 1: Homebrew',
    'Step 2: uv',
    'Step 3: Python',
    'Step 3b: pywinpty',
    'Step 4: Perl',
    'Step 5: Bash',
    'Step 6: Node.js',
    'Step 7: Rust (cargo)',
    'Step 8: Go',
    'Step 9: gh CLI',
    'Step 10: gh authentication',
    'Step 11: repos directory',
    'Step 11b: Google Drive detection',
    'Step 12: Writing config',
    'Step 13: Install aitools command',
    'Step 14: Shell integration',
    'Step 15: Claude Code CLI',
    'Step 16: Antigravity',
    'Step 16b: OpenAI Codex CLI',
    'Step 16c: OpenCode CLI',
    'Step 17: Vercel CLI',
    'Step 18: Pandoc',
    'Step 19: Typst',
    'Step 20: Modal CLI',
    'Step 21: Datadog CLI',
    'Step 21b: markdownlint-cli2',
    'Step 22: Google Chrome',
    'Step 23: Deployed harness',
    'Step 24: Deploy configurations',
);

my @found;
my $pat = $kind eq 'sh' ? qr/^log "(Step [^"]+)"/m : qr/^Log "(Step [^"]+)"/m;
while ($t =~ /$pat/g) {
    push @found, $1;
}

if (@found != @expected_steps) {
    print STDERR "step count mismatch in $path: got " . scalar(@found) . ", expected " . scalar(@expected_steps) . "\n";
    print STDERR "  got: " . join(', ', @found) . "\n";
    exit 1;
}

for my $i (0 .. $#expected_steps) {
    my $want = $expected_steps[$i];
    my $got  = $found[$i];
    if (index($got, $want) != 0) {
        print STDERR "step[$i] mismatch in $path: got '$got', expected prefix '$want'\n";
        exit 1;
    }
}
exit 0;
PERL

check "order: scripts/aitools-install.sh matches exact Phases A-E step sequence" \
    "perl '$ORDER_CHECK_PL' '$ROOT/scripts/aitools-install.sh' sh"

check "order: scripts/aitools-install.ps1 matches exact Phases A-E step sequence" \
    "perl '$ORDER_CHECK_PL' '$ROOT/scripts/aitools-install.ps1' ps1"

check "order: install_tool and Get-InstallTool map setup-markdownlint-cli2 -> markdownlint-cli2" "perl -e '
    sub readf { local \$/; open my \$f, \"<\", \$_[0] or die \$!; my \$s = <\$f>; \$s =~ s/\\r//g; return \$s; }
    my \$sh = readf(\$ARGV[0]);
    my \$ps = readf(\$ARGV[1]);
    exit((\$sh =~ /setup-markdownlint-cli2\\)\\s*printf\\s+\\x27markdownlint-cli2\\x27/ && \$ps =~ /\"setup-markdownlint-cli2\"\\s*\\{\\s*return\\s+\"markdownlint-cli2\"\\s*\\}/) ? 0 : 1);
' '$ROOT/scripts/aitools-install.sh' '$ROOT/scripts/aitools-install.ps1'"

check "order: aitools-install.sh and .ps1 have identical Step 24 deploy script order" "perl -e '
    sub readf { local \$/; open my \$f, \"<\", \$_[0] or die \$!; my \$s = <\$f>; \$s =~ s/\\r//g; return \$s; }
    my \$sh = readf(\$ARGV[0]);
    my \$ps = readf(\$ARGV[1]);
    my @want = qw(
        setup-user-claude
        setup-user-opencode
        setup-user-agents
        setup-user-cursor
        setup-user-antigravity
        setup-user-codex
        setup-user-mcp
        setup-cursor-ide-mcp
        setup-user-skills
        setup-user-settings
        setup-user-hooks
    );
    \$sh =~ /^DEPLOY_SCRIPTS=\"([^\"]+)\"/m or die \"no DEPLOY_SCRIPTS in sh\\n\";
    my @sh_list = map { s/\\.sh\$//r } split /\\s+/, \$1;
    \$ps =~ /\\\$deployScripts = \@\\((.*?)\\)/s or die \"no deployScripts in ps1\\n\";
    my @ps_list = map { s/\\.ps1\$//r } (\$1 =~ /\"([^\"]+)\"/g);
    my \$w = join(\",\", @want);
    exit((join(\",\", @sh_list) eq \$w && join(\",\", @ps_list) eq \$w) ? 0 : 1);
' '$ROOT/scripts/aitools-install.sh' '$ROOT/scripts/aitools-install.ps1'"

check "markers: install log helpers & options extraction markers preserved in .sh and .ps1" "perl -e '
    for my \$p (@ARGV) {
        local \$/; open my \$f, \"<\", \$p or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
        for my \$m (
            \"# --- BEGIN install log helpers\",
            \"# --- END install log helpers ---\",
            \"# --- BEGIN install log options\",
            \"# --- END install log options ---\",
        ) {
            exit 1 if index(\$t, \$m) < 0;
        }
    }
    exit 0;
' '$ROOT/scripts/aitools-install.sh' '$ROOT/scripts/aitools-install.ps1'"

# ---------------------------------------------------------------------------
# 2. H5: Unified deploy_configs / Deploy-Configs order
# ---------------------------------------------------------------------------
check "H5: scripts/aitools deploy_configs matches unified Phase E order (cursor before cursor-ide-mcp)" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
    \$t =~ /^ +local deploy_scripts=\"([^\"]+)\"/m or exit 1;
    my \$want = \"deploy-harness.sh setup-user-claude.sh setup-user-opencode.sh setup-user-agents.sh setup-user-cursor.sh setup-user-antigravity.sh setup-user-codex.sh setup-user-mcp.sh setup-cursor-ide-mcp.sh setup-user-skills.sh setup-user-settings.sh setup-user-hooks.sh\";
    exit((\$1 eq \$want) ? 0 : 1);
' '$ROOT/scripts/aitools'"

check "H5: scripts/aitools.ps1 Deploy-Configs matches unified Phase E order (cursor before cursor-ide-mcp)" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
    \$t =~ /^ +\\\$deployScripts = \@\\(([^\\n]+)\\)/m or exit 1;
    my @got = (\$1 =~ /\"([^\"]+)\"/g);
    my @want = qw(
        deploy-harness.ps1
        setup-user-claude.ps1
        setup-user-opencode.ps1
        setup-user-agents.ps1
        setup-user-cursor.ps1
        setup-user-antigravity.ps1
        setup-user-codex.ps1
        setup-user-mcp.ps1
        setup-cursor-ide-mcp.ps1
        setup-user-skills.ps1
        setup-user-settings.ps1
        setup-user-hooks.ps1
    );
    exit((join(\",\", @got) eq join(\",\", @want)) ? 0 : 1);
' '$ROOT/scripts/aitools.ps1'"

check "H5: all four orchestrators map setup-user-agents -> agents skills, setup-user-antigravity -> antigravity, setup-user-codex/setup-codex -> codex, and setup-user-opencode/setup-opencode -> opencode" "perl -e '
    sub readf { local \$/; open my \$f, \"<\", \$_[0] or exit 1; my \$s = <\$f>; \$s =~ s/\\r//g; return \$s; }
    my (\$a_sh, \$a_ps, \$i_sh, \$i_ps) = map { readf(\$_) } @ARGV;
    exit 1 unless \$a_sh =~ /setup-user-agents\\)\\s+tool=\"agents skills\"/;
    exit 1 unless \$a_sh =~ /setup-user-antigravity\\)\\s+tool=\"antigravity\"/;
    exit 1 unless \$a_sh =~ /setup-user-codex\\)\\s+tool=\"codex\"/;
    exit 1 unless \$a_sh =~ /setup-user-opencode\\)\\s+tool=\"opencode\"/;
    exit 1 if \$a_sh =~ /antigravity plugin/;
    exit 1 unless \$a_ps =~ /\"setup-user-agents\"\\s*\\{\\s*\"agents skills\"/;
    exit 1 unless \$a_ps =~ /\"setup-user-antigravity\"\\s*\\{\\s*\"antigravity\"/;
    exit 1 unless \$a_ps =~ /\"setup-user-codex\"\\s*\\{\\s*\"codex\"/;
    exit 1 unless \$a_ps =~ /\"setup-user-opencode\"\\s*\\{\\s*\"opencode\"/;
    exit 1 if \$a_ps =~ /antigravity plugin/;
    exit 1 unless \$i_sh =~ /setup-codex\\)\\s+printf '\''codex'\''/;
    exit 1 unless \$i_sh =~ /setup-opencode\\)\\s+printf '\''opencode'\''/;
    exit 1 unless \$i_sh =~ /setup-user-agents\\)\\s+printf '\''agents skills'\''/;
    exit 1 unless \$i_sh =~ /setup-user-antigravity\\)\\s+printf '\''antigravity'\''/;
    exit 1 unless \$i_sh =~ /setup-user-codex\\)\\s+printf '\''codex'\''/;
    exit 1 unless \$i_sh =~ /setup-user-opencode\\)\\s+printf '\''opencode'\''/;
    exit 1 if \$i_sh =~ /antigravity plugin/;
    exit 1 unless \$i_ps =~ /\"setup-codex\"\\s*\\{\\s*return\\s+\"codex\"/;
    exit 1 unless \$i_ps =~ /\"setup-opencode\"\\s*\\{\\s*return\\s+\"opencode\"/;
    exit 1 unless \$i_ps =~ /\"setup-user-agents\"\\s*\\{\\s*return\\s+\"agents skills\"/;
    exit 1 unless \$i_ps =~ /\"setup-user-antigravity\"\\s*\\{\\s*return\\s+\"antigravity\"/;
    exit 1 unless \$i_ps =~ /\"setup-user-codex\"\\s*\\{\\s*return\\s+\"codex\"/;
    exit 1 unless \$i_ps =~ /\"setup-user-opencode\"\\s*\\{\\s*return\\s+\"opencode\"/;
    exit 1 if \$i_ps =~ /antigravity plugin/;
    exit 0;
' '$ROOT/scripts/aitools' '$ROOT/scripts/aitools.ps1' '$ROOT/scripts/aitools-install.sh' '$ROOT/scripts/aitools-install.ps1'"

# ---------------------------------------------------------------------------
# 2b. Codex + OpenCode in one install order: setup-user-opencode before
#     setup-user-agents (so ~/.config/opencode exists when ~/.agents/skills/ is
#     filled) and setup-user-codex present once, in all four orchestrators;
#     the live run (section 4) also runs setup-codex (16b) then setup-opencode (16c)
# ---------------------------------------------------------------------------
COMBINED_PL="$TMP_ROOT/check-codex-opencode.pl"
cat > "$COMBINED_PL" <<'PERL'
use strict;
use warnings;
# static: ARGV = scripts/aitools scripts/aitools.ps1 scripts/aitools-install.sh scripts/aitools-install.ps1
# trace:  ARGV = trace-order file written by the stubbed live install
my $mode = shift @ARGV;
sub readf {
    my ($p) = @_;
    open my $f, '<', $p or die "cannot open $p: $!\n";
    local $/;
    my $s = <$f>;
    close $f;
    $s =~ s/\r//g;
    return $s;
}
my %lists;
if ($mode eq 'static') {
    my ($a_sh, $a_ps, $i_sh, $i_ps) = @ARGV;
    my $t = readf($a_sh);
    $lists{$a_sh} = [split /\s+/, $1] if $t =~ /^ +local deploy_scripts="([^"]+)"/m;
    $t = readf($a_ps);
    $lists{$a_ps} = [$1 =~ /"([^"]+)"/g] if $t =~ /^ +\$deployScripts = @\(([^\n]+)\)/m;
    $t = readf($i_sh);
    $lists{$i_sh} = [split /\s+/, $1] if $t =~ /^DEPLOY_SCRIPTS="([^"]+)"/m;
    $t = readf($i_ps);
    $lists{$i_ps} = [$1 =~ /"([^"]+)"/g] if $t =~ /\$deployScripts = @\((.*?)\)/s;
    for my $p ($a_sh, $a_ps, $i_sh, $i_ps) {
        die "no Phase E deploy list found in $p\n" unless $lists{$p};
    }
} else {
    my ($trace) = @ARGV;
    $lists{$trace} = [grep { length } split /\n/, readf($trace)];
}
my $bad = 0;
for my $name (sort keys %lists) {
    my @l = map { (my $x = $_) =~ s/\.(?:sh|ps1)$//; $x } @{ $lists{$name} };
    my (%idx, %count);
    for my $i (0 .. $#l) {
        $idx{$l[$i]} = $i unless exists $idx{$l[$i]};
        $count{$l[$i]}++;
    }
    my @need = qw(setup-user-opencode setup-user-agents setup-user-codex);
    push @need, qw(setup-codex setup-opencode) if $mode eq 'trace';
    my $ok = 1;
    for my $n (@need) {
        my $c = $count{$n} // 0;
        if ($c != 1) {
            print STDERR "$name: $n appears $c time(s), expected exactly 1\n";
            $ok = 0;
        }
    }
    if ($ok && $idx{'setup-user-opencode'} > $idx{'setup-user-agents'}) {
        print STDERR "$name: setup-user-opencode runs after setup-user-agents\n";
        $ok = 0;
    }
    if ($ok && $mode eq 'trace'
        && !($idx{'setup-codex'} < $idx{'setup-opencode'} && $idx{'setup-opencode'} < $idx{'setup-user-opencode'})) {
        print STDERR "$name: expected setup-codex (16b), then setup-opencode (16c), before Phase E\n";
        $ok = 0;
    }
    $bad++ unless $ok;
}
exit($bad ? 1 : 0);
PERL

check "combined: all four orchestrators run setup-user-opencode before setup-user-agents and setup-user-codex exactly once" \
    "perl '$COMBINED_PL' static '$ROOT/scripts/aitools' '$ROOT/scripts/aitools.ps1' '$ROOT/scripts/aitools-install.sh' '$ROOT/scripts/aitools-install.ps1'"

# ---------------------------------------------------------------------------
# 3. Agent Relay Channel retirement checks (Commander 2026-12-29)
# ---------------------------------------------------------------------------
check "relay retired: 6 Agent Relay Channel files are removed" \
    "[ ! -e '$ROOT/scripts/sync-relay-to-cursor-agents.py' ] && [ ! -e '$ROOT/scripts/relay-outbound-prompt.sh' ] && [ ! -e '$ROOT/scripts/relay-outbound-prompt.ps1' ] && [ ! -e '$ROOT/tests/relay-outbound/test-relay-outbound.sh' ] && [ ! -e '$ROOT/tests/relay-outbound/test-relay-outbound.ps1' ] && [ ! -e '$ROOT/.aitools/channel/relay.md' ]"

check "relay retired: aitools-install.{sh,ps1} have no Step 25 or relay sync caller" "perl -e '
    for my \$p (@ARGV) {
        local \$/; open my \$f, \"<\", \$p or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
        exit 1 if \$t =~ /Step 25:|sync-relay-to-cursor-agents\\.py|run_relay_sync|Invoke-RelaySync/;
    }
    exit 0;
' '$ROOT/scripts/aitools-install.sh' '$ROOT/scripts/aitools-install.ps1'"

check "relay retired: scripts/aitools and scripts/aitools.ps1 have no relay sync or outbound prompt callers" "perl -e '
    for my \$p (@ARGV) {
        local \$/; open my \$f, \"<\", \$p or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
        exit 1 if \$t =~ /sync-relay-to-cursor-agents\\.py|Sync-RelayToCursorAgents|relay-outbound-prompt|run_relay_sync|Invoke-RelaySync|relay_outbound_prompt|Invoke-RelayOutboundPrompt/;
    }
    exit 0;
' '$ROOT/scripts/aitools' '$ROOT/scripts/aitools.ps1'"

check "relay retired: scripts/build-deploy.sh has no sync-relay-to-cursor-agents.py check" \
    "! grep -F 'sync-relay-to-cursor-agents.py' '$ROOT/scripts/build-deploy.sh' >/dev/null"

check "relay retired: scripts/hh.{sh,ps1} have no relay.md or relay-outbound-prompt callers" "perl -e '
    for my \$p (@ARGV) {
        local \$/; open my \$f, \"<\", \$p or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
        exit 1 if \$t =~ /relay\\.md|relay-outbound-prompt|relay_outbound_prompt|Invoke-RelayOutboundPrompt/;
    }
    exit 0;
' '$ROOT/scripts/hh.sh' '$ROOT/scripts/hh.ps1'"

check "relay retired: aitools-lib.{sh,ps1} removed run_relay_sync/Invoke-RelaySync while preserving child-log relay" "perl -e '
    sub readf { local \$/; open my \$f, \"<\", \$_[0] or exit 1; my \$s = <\$f>; \$s =~ s/\\r//g; return \$s; }
    my \$sh = readf(\$ARGV[0]);
    my \$ps = readf(\$ARGV[1]);
    exit 1 if \$sh =~ /\\brun_relay_sync\\b/ || \$ps =~ /\\bInvoke-RelaySync\\b/;
    exit 1 unless \$sh =~ /\\brun_child_relayed\\(\\)\\s*\\{/ && \$ps =~ /function Invoke-ChildRelayed\\b/ && \$ps =~ /function Test-AitLibRelayed\\b/;
    exit 0;
' '$ROOT/scripts/aitools-lib.sh' '$ROOT/scripts/aitools-lib.ps1'"

# ---------------------------------------------------------------------------
# 4. H6 & live runtime order + Step 23 abort + H7 harness_python
# ---------------------------------------------------------------------------
check "H6 static: aitools-install.sh wires \$HOME/.local/bin and \$HOME/.cargo/bin on PATH" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    exit((\$t =~ /\\\$HOME\\/\\.local\\/bin/ && \$t =~ /\\\$HOME\\/\\.cargo\\/bin/) ? 0 : 1);
' '$ROOT/scripts/aitools-install.sh'"

PERL_H6_CHECK="$TMP_ROOT/check-h6.pl"
cat > "$PERL_H6_CHECK" <<'PERL'
use strict;
use warnings;
my ($trace, $step, $mode, $dir) = @ARGV;
open my $fh, '<', $trace or exit 1;
while (my $l = <$fh>) {
    chomp $l;
    next unless $l =~ /^\Q$step\E\|(.*)$/;
    my $p = $1;
    if ($mode eq 'first') {
        exit(($p =~ /^\Q$dir\E(?::|$)/) ? 0 : 1);
    } elsif ($mode eq 'has') {
        exit((":$p:" =~ /:\Q$dir\E:/) ? 0 : 1);
    }
}
exit 1;
PERL

build_install_fixture() {
    local name="$1"
    C="$TMP_ROOT/$name"
    local r="$C/repo" h="$C/home" b="$C/bin"
    mkdir -p "$r/scripts" "$h/.aitools" "$b" "$C/repos" "$C/logs"
    cp "$ROOT/scripts/aitools-install.sh" "$ROOT/scripts/aitools-lib.sh" "$r/scripts/"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$r/scripts/aitools"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$r/scripts/hh.sh"
    chmod +x "$r/scripts/aitools" "$r/scripts/hh.sh"

    local s
    for s in \
        setup-brew setup-uv setup-python setup-pywinpty setup-perl setup-bash \
        setup-rust setup-go setup-gh-cli setup-user-config setup-user-shell \
        setup-antigravity setup-codex setup-opencode setup-vercelcli setup-pandoc setup-typst setup-modal \
        setup-datadog setup-markdownlint-cli2 setup-google-chrome deploy-harness \
        setup-user-claude setup-user-opencode setup-user-agents setup-user-cursor setup-user-antigravity \
        setup-user-codex setup-user-mcp setup-cursor-ide-mcp setup-user-skills \
        setup-user-settings setup-user-hooks; do
        cat > "$r/scripts/$s.sh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "$s" >> "\$HOME/trace-order"
printf '%s|%s\n' "$s" "\$PATH" >> "\$HOME/trace-path"
exit 0
STUB
        chmod +x "$r/scripts/$s.sh"
    done

    cat > "$b/node" <<'NODE'
#!/usr/bin/env bash
printf 'v22.0.0\n'
NODE
    cat > "$b/claude" <<'CLAUDE'
#!/usr/bin/env bash
case "${1:-}" in
    --version) printf '2.1.0 (stub)\n' ;;
    update) printf 'already up to date\n' ;;
esac
exit 0
CLAUDE
    chmod +x "$b/node" "$b/claude"
}

build_install_fixture "live-order"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID -u AITOOLS_SUPPRESS_SUMMARY_DISPLAY \
    HOME="$C/home" \
    PATH="$C/bin:/usr/bin:/bin" \
    AITOOLS_LOG_DIR="$C/logs" \
    AITOOLS_SUMMARY_FILE="$C/summary" \
    AITOOLS_SUPPRESS_SUMMARY_DISPLAY=1 \
    "$TB" "$C/repo/scripts/aitools-install.sh" \
    --skip-gh-auth --skip-drive-detection --repos-path "$C/repos" \
    < /dev/null > "$C/out" 2>&1
printf '%s\n' "$?" > "$C/rc"

EXPECTED_LIVE_ORDER="setup-brew
setup-uv
setup-python
setup-pywinpty
setup-perl
setup-bash
setup-rust
setup-go
setup-gh-cli
setup-user-config
setup-user-shell
setup-antigravity
setup-codex
setup-opencode
setup-vercelcli
setup-pandoc
setup-typst
setup-modal
setup-datadog
setup-markdownlint-cli2
setup-google-chrome
deploy-harness
setup-user-claude
setup-user-opencode
setup-user-agents
setup-user-cursor
setup-user-antigravity
setup-user-codex
setup-user-mcp
setup-cursor-ide-mcp
setup-user-skills
setup-user-settings
setup-user-hooks"

check "live install: exits 0 under isolated HOME" "[ \"\$(cat '$C/rc')\" = 0 ]"
check "live install: runtime execution order matches exact Phases A-E sequence" \
    "[ \"\$(cat '$C/home/trace-order')\" = \"\$EXPECTED_LIVE_ORDER\" ]"
check "H6 live: setup-python sees \$HOME/.local/bin FIRST on PATH (ahead of brew/system)" \
    "perl '$PERL_H6_CHECK' '$C/home/trace-path' setup-python first '$C/home/.local/bin'"
check "H6 live: setup-datadog sees \$HOME/.cargo/bin on PATH" \
    "perl '$PERL_H6_CHECK' '$C/home/trace-path' setup-datadog has '$C/home/.cargo/bin'"
check "combined live: one install runs setup-codex then setup-opencode, setup-user-opencode before setup-user-agents, and setup-user-codex once" \
    "perl '$COMBINED_PL' trace '$C/home/trace-order'"

# H7 behavioral: uv shim at $HOME/.local/bin/python3 wins in harness_python
C="$TMP_ROOT/live-h7-shim"
mkdir -p "$C/home/.local/bin" "$C/bin"
cat > "$C/home/.local/bin/python3" <<'PYSHIM'
#!/usr/bin/env bash
exit 0
PYSHIM
chmod +x "$C/home/.local/bin/python3"
H7_GOT=$(env HOME="$C/home" PATH="$C/bin:/usr/bin:/bin" \
    "$TB" -c 'source "$1"; harness_python' _ "$ROOT/scripts/aitools-lib.sh" 2>"$C/out")
H7_RC=$?
check "H7 live: harness_python resolves \$HOME/.local/bin/python3 uv shim first" \
    "[ '$H7_RC' = 0 ] && [ '$H7_GOT' = '$C/home/.local/bin/python3' ]"

# Step 23 deploy-harness abort (exit 2) stops BEFORE Step 24
build_install_fixture "live-abort"
cat > "$C/repo/scripts/deploy-harness.sh" <<'ABORT'
#!/usr/bin/env bash
printf 'deploy-harness\n' >> "$HOME/trace-order"
exit 2
ABORT
chmod +x "$C/repo/scripts/deploy-harness.sh"
env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID -u AITOOLS_SUPPRESS_SUMMARY_DISPLAY \
    HOME="$C/home" \
    PATH="$C/bin:/usr/bin:/bin" \
    AITOOLS_LOG_DIR="$C/logs" \
    AITOOLS_SUMMARY_FILE="$C/summary" \
    AITOOLS_SUPPRESS_SUMMARY_DISPLAY=1 \
    "$TB" "$C/repo/scripts/aitools-install.sh" \
    --skip-gh-auth --skip-drive-detection --repos-path "$C/repos" \
    < /dev/null > "$C/out" 2>&1
printf '%s\n' "$?" > "$C/rc"

check "Step 23 abort: deploy-harness exit 2 stops installer with exit 2" "[ \"\$(cat '$C/rc')\" = 2 ]"
check "Step 23 abort: Phase D (setup-google-chrome) ran before Step 23 abort, and Step 24 did NOT run" \
    "grep -qx 'setup-google-chrome' '$C/home/trace-order' && ! grep -E '^(setup-user-claude|setup-user-cursor|setup-user-hooks)$' '$C/home/trace-order' >/dev/null"

# ---------------------------------------------------------------------------
# 5. H3: macOS setup-perl.sh checks system perl before failing on missing brew
# ---------------------------------------------------------------------------
C=""
check "H3 static: scripts/setup-perl.sh checks command -v perl before requiring brew on macOS" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>;
    \$t =~ /macos\)(.*?)\\*\\)/s or exit 1;
    my \$mac = \$1;
    my \$p_perl = index(\$mac, \"command -v perl\");
    my \$p_brew = index(\$mac, \"command -v brew\");
    exit((\$p_perl >= 0 && \$p_brew > \$p_perl) ? 0 : 1);
' '$ROOT/scripts/setup-perl.sh'"

if [ "$PLATFORM" = "macos" ]; then
    # macOS: system /usr/bin/perl present, NO brew on PATH -> exit 0, OK|perl|...
    C="$TMP_ROOT/h3-macos-nobrew"
    mkdir -p "$C/home" "$C/logs"
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID \
        HOME="$C/home" \
        PATH="/usr/bin:/bin" \
        AITOOLS_LOG_DIR="$C/logs" \
        AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$ROOT/scripts/setup-perl.sh" < /dev/null > "$C/out" 2>&1
    printf '%s\n' "$?" > "$C/rc"
    check "H3 macOS: setup-perl.sh succeeds with system perl when brew is absent" \
        "[ \"\$(cat '$C/rc')\" = 0 ] && grep '^OK|perl|' '$C/summary' >/dev/null && ! grep 'Homebrew not found' '$C/summary' >/dev/null"

    # macOS: NEITHER perl nor brew on PATH -> exit 1, ERROR|perl|Homebrew not found
    C="$TMP_ROOT/h3-macos-noperl-nobrew"
    mkdir -p "$C/home" "$C/logs" "$C/minbin"
    : > "$C/summary"
    # Populate a minimal POSIX bin without perl or brew
    for cmd in uname dirname basename mkdir rm tr cat date sed grep printf env mktemp wc head tail cut; do
        cmd_path="$(command -v "$cmd" 2>/dev/null || true)"
        if [ -n "$cmd_path" ]; then ln -sf "$cmd_path" "$C/minbin/$cmd"; fi
    done
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID \
        HOME="$C/home" \
        PATH="$C/minbin" \
        AITOOLS_LOG_DIR="$C/logs" \
        AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$ROOT/scripts/setup-perl.sh" < /dev/null > "$C/out" 2>&1
    printf '%s\n' "$?" > "$C/rc"
    check "H3 macOS: setup-perl.sh fails cleanly with Homebrew not found when BOTH perl and brew absent" \
        "[ \"\$(cat '$C/rc')\" = 1 ] && grep '^ERROR|perl|Homebrew not found|' '$C/summary' >/dev/null"
else
    # Linux: setup-perl.sh verifies system perl cleanly
    C="$TMP_ROOT/h3-linux"
    mkdir -p "$C/home" "$C/logs"
    : > "$C/summary"
    env -u AITOOLS_FORCE -u AITOOLS_DRY_RUN -u AITOOLS_RUN_ID \
        HOME="$C/home" \
        AITOOLS_LOG_DIR="$C/logs" \
        AITOOLS_SUMMARY_FILE="$C/summary" \
        "$TB" "$ROOT/scripts/setup-perl.sh" < /dev/null > "$C/out" 2>&1
    printf '%s\n' "$?" > "$C/rc"
    check "H3 Linux: setup-perl.sh verifies system perl (exit 0, OK|perl|...)" \
        "[ \"\$(cat '$C/rc')\" = 0 ] && grep '^OK|perl|' '$C/summary' >/dev/null"
fi

# --- 6. CLI usage text has no retired relay / Step 25 references ---
check "usage: scripts/aitools --help has no retired relay or Step 25 text" \
    "! '$TB' '$ROOT/scripts/aitools' --help | grep -iE 'Step 25|Step 22|relay|AGENTS\\.md' >/dev/null"

check "usage: scripts/aitools.ps1 Show-Usage has no retired relay or Step 25 text" "perl -e '
    local \$/; open my \$f, \"<\", \$ARGV[0] or exit 1; my \$t = <\$f>; \$t =~ s/\\r//g;
    \$t =~ /function Show-Usage \\{(.*?)\\n\\}/s or exit 1;
    my \$u = \$1;
    exit((\$u !~ /Step 25|Step 22|relay|AGENTS\\.md/i) ? 0 : 1);
' '$ROOT/scripts/aitools.ps1'"

printf '\n%d passed, %d failed, %d skipped (%s, bash %s, %d s)\n' \
    "$PASS" "$FAIL" "$SKIP" "$PLATFORM" "$("$TB" -c 'echo $BASH_VERSION')" "$(( $(date +%s) - SUITE_START ))"
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
