# Plan Execution -- Detail Reference

Companion to the plan-execution rule, a project rule retired on 2026-10-31
(commander). This file keeps the sub-agent execution pattern, rule injection
template, and verification protocol for plans that choose to use them.

## Why

I17 (2026-03-05): `-ErrorAction SilentlyContinue` written without result check in
aitools-lib.ps1 during a 9-part plan. Root cause: rule fade across long execution.
Same pattern as I1 (batch size), I7 and I11 (error-handling in plan-phase code).
Fourth occurrence of error-suppression violations despite prior remediations.

Structural fix: fresh sub-agents per batch ensure rules are front-and-center in
context, not faded 50K tokens back.

## When to use sub-agents

Subagent-first execution is the recursive default across all harnesses whenever
work exceeds a few quick, low-context turns (`@shared/rules/subagent-first.md`,
RFI `1d6c-7a`/`7b`). The thresholds below remain the hard floor for code
batches that edit scripts or shared libraries:

| Condition | Sub-agent required? |
|-----------|-------------------|
| 3+ code files in the plan | Yes |
| Any change to `scripts/aitools-lib.sh` or `.ps1` | Yes |
| Any change to `scripts/build-deploy.sh` | Yes |
| 1-2 code files, no lib changes | Optional (direct execution OK if quick/low-context; see `@shared/rules/subagent-first.md`) |

Plans below the threshold still require the error-handling audit step (section 4).

## Plan structure requirements

Every code batch in the plan must include:

1. **File list** -- exact paths to read and modify
2. **Verbatim edits** -- exact target / replacement text for each change (`old_string` / `new_string` in Claude Code `Edit`, `Target` / `Replacement` in Antigravity `edit_file`, or equivalent edit tool parameters)
3. **Error-handling audit** -- checklist applied to each code block (see section 4)
4. **Verification steps** -- syntax checks, build, compliance

## Sub-agent prompt template

The template carries the error-handling rules this pattern exists for. The
other delegation-duty elements (rules, skills, operational learning,
`WRITE_BLOCKED`, explicit paths, name prefix) come from the `/delegate`
skill; the lines below include the ones every batch needs. In Antigravity,
final plain-text output from a subagent is **not** relayed to the caller, so
every prompt and mission brief MUST also instruct the subagent to hand back
its report via `send_message` to the parent's `Conversation ID`
(`@reference/tool-ops-antigravity.md`).

```
You are [NAME] (e.g. S3-Batch2), modifying files in the aitools repo.
Apply the exact edits below. Do NOT improvise or add code not specified
in the edits.

If you write any Markdown file, start its name with `[NAME]-` (D-DEL1).
If a write or tool call is denied, output `WRITE_BLOCKED: <what> --
<denial text>` and do not retry it in another form.

## Error-handling rules (non-negotiable)

These rules apply to ALL code you write or modify:

1. Every `-ErrorAction SilentlyContinue` MUST have a null/empty check within 3 lines
2. Every `2>/dev/null` MUST have a comment explaining why AND a result check
3. Every `|| true` MUST have a comment explaining why AND a result check
4. Every try/catch MUST have a catch that logs or re-throws; empty catch {} is NEVER OK
5. Exception: command-existence checks (Get-Command, command -v) with explicit fallback
6. Every error is logged with write_error/Write-AitError TOOL WHAT REASON, the
   reason taken from error_reason/Get-AitErrorReason over the captured output;
   log_error/LogError only when its text already states the cause. Never
   write_summary WARN or ERROR (reference/logging.md section 8)
7. Prefer `-ErrorAction Stop` with try/catch over `-ErrorAction SilentlyContinue`
8. `rm -f` in bash is OK for cleanup (ignores nonexistent; targeted, not blanket)

## Edits to apply

[verbatim edits from plan]

## After applying edits

Report what you changed. Flag any concern about the edits.
(Antigravity subagents: send your report and AAR via `send_message` to
`Recipient: [PARENT_CONVERSATION_ID]` — plain text alone is not relayed.)
```

## Error-handling audit checklist

Before approving any plan code block, verify each line against:

| Pattern | Required | Check |
|---------|----------|-------|
| `-ErrorAction SilentlyContinue` | Null check within 3 lines | Does the next 1-3 lines test the result? |
| `-ErrorAction Stop` | try/catch wrapping | Is the call inside a try block? |
| `2>/dev/null` | Comment + result check | Is there a `#` comment AND an if/test? |
| `\|\| true` | Comment + result check | Is there a `#` comment AND a subsequent check? |
| `try { } catch { }` | Catch body non-empty | Does catch log or re-throw? |
| `log_error` / `LogError` | A reason | Should it be `write_error` / `Write-AitError` with a reason? Kept only when its text already states the cause |
| `write_error` / `Write-AitError` | Non-empty reason | Is REASON derived (`error_reason` / `Get-AitErrorReason` over the captured output, or the exception), not empty? |
| `write_summary WARN` / `ERROR` | None (retired) | Replaced by `write_warn`, `write_action` or `write_error` (`reference/logging.md` 8.2)? |
| `Get-Content` (no -ErrorAction) | Error handling present | Is this in a try/catch or have -ErrorAction? |
| `cp` / `Copy-Item` | Failure handling | What happens if the copy fails? |

## Verification protocol

After each sub-agent batch:

1. **Spot-check**: Main agent reads modified files, compares key sections to plan
2. **Syntax**: `bash -n` for `.sh`; `pwsh -NoProfile -Command '..ParseFile..'` for `.ps1`
3. **Compliance scan**: Search for `-ErrorAction SilentlyContinue` (using `Grep` in Claude Code or `grep` via `run_command` in Antigravity) -- verify each has a result check
4. **Build**: `HOME="<isolated-home>" AITOOLS_USER_REPO_PATH="<temp-dotprofile>" bash scripts/build-deploy.sh` (after lib or setup script changes) -- **never** run `build-deploy.sh` against the real `HOME` from an agent; always use an isolated `HOME` with a temporary copy of the dotprofile (`@.claude/rules/deploy-paths.md`, `/delegate` skill)
5. **Functional**: dry-run where applicable (also under an isolated `HOME` when testing setup scripts)
