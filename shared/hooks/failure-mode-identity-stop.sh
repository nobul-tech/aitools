#!/usr/bin/env bash
# failure-mode-identity-stop.sh -- Claude Code Stop hook (stub)
# Status: STUB — exit 0 no-op. Placeholder for identity reinforcement.
# Grok Build session-end filter: a payload with a "reason" key whose value is
# not "end_turn" (Grok Build's session-end Stop: "shutdown", "channel_closed",
# whose decision Grok Build ignores; measured, b2eb-1-gbprobe 2026-12-10)
# exits 0 before the hook's logic. A narrowing: Claude Code's Stop has no
# "reason" and runs as before, as does "end_turn". Add the logic below it.
set -euo pipefail

INPUT=$(cat)

_gb_reason='"reason"[[:space:]]*:[[:space:]]*"'
_gb_end_turn='"reason"[[:space:]]*:[[:space:]]*"end_turn"'
if [[ "$INPUT" =~ $_gb_reason ]] && ! [[ "$INPUT" =~ $_gb_end_turn ]]; then
    exit 0
fi

exit 0
