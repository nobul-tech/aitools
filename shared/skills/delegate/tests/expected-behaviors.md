# `/delegate` expected behaviors

## Intent

### Purpose

Define the observable behavioral criteria that verify `/delegate` auto-trigger
boundaries, ten-element prompt completeness, multi-harness rule deduplication,
repository-overridable shipping, and verification practices.

### Scope

Expected behaviors for `../SKILL.md`, its skill-relative `references/*.md`,
and `../evals/evals.json` across all five supported harnesses (Claude Code,
Cursor / Grok Build 2.x, Antigravity, Codex, and OpenCode).

### Audience

Agents and maintainers running skill evaluations, reviewing changes to
`/delegate`, or auditing delegation compliance.

## Auto-trigger tests

Should auto-load when:

- About to launch a subagent (`Agent` in Claude Code, `Task` in Grok Build,
  `invoke_subagent` or `swarm` in Antigravity, `spawn_agent` in Codex, or
  `subagent` in OpenCode)
- About to launch a workflow or author a workflow script (`Workflow`,
  `Execute`, `run_workflow`)
- Writing a mission brief for a parallel, background, or cloud session
- `delegation-duty-guard` warns about missing elements or advisories
- A mission stopped short or returned an unclear outcome (D-DEL14)
- Starting a session, recovering after compaction, or asked "how should I
  brief this delegate?"
- User says `/delegate`

Should not auto-load for:

- Producing a session handoff (use `/handoff`)
- Checking running missions (use `/mission-control`)
- Ordinary inline coding work involving no delegate

## Prompt and brief contract

- Every drafted prompt carries all ten elements: identity, required context,
  skills (`/delegate` first), operational learning, parent and ancestor
  transcripts, conflict priority (four D-DEL6 precedence levels, using
  precedence-level terminology exclusively), `WRITE_BLOCKED` permissions
  handling, verbatim name prefix (D-DEL1), mission brief path with verbatim
  objectives (D-DEL8, D-DEL10), and `/scratch`.
- The `../SKILL.md` example prompt scores 10/10 with zero advisories under
  the ten-element delegation scorer across every harness.
- Brief `provenance` records `modified_rules: none | <paths>` computed from
  `git diff --name-only origin/main..HEAD`.
- Brief Schema v1 supports the optional `pr_contract` slot naming the target
  repository's PR skill, PR template, and local pre-flight command, and omits
  retired fields (`access`, `name_prefix`, `duties`, `return`).
- Brief `required-context` uses `<parentSid4>-RC<NNN>` IDs, with RC001 set to
  `/delegate` `read in full` (except Leaf Read-Only Option (b) leaves).
- Prompts list RC IDs in execution order, remind always-on items, and carry
  `modified_rules:` without copying detailed file paths out of the brief.
- Always-required Option (b) items appear in order 1 through 7, including
  restored item 7 (`skills front matter — read frontmatter only`).
- User-scope and repo-scope `CLAUDE.md`, `AGENTS.md`, and `GEMINI.md` are
  named rather than pathed, scoped to the active harness, and explicitly
  exclude `~/.cursor/AGENTS.md` on every non-Cursor harness.
- Rules are listed by scope and base directory with YAML `paths:` filtering,
  without hardcoding repository harness directories in the user-scope skill.
- Skill and front-matter paths use repo-relative or user-relative paths,
  falling back to absolute paths only outside both trees, and include explicit
  `read in full` or `read frontmatter only` instructions.
- Mission names follow `M<ssid4>-<NNN>-<mission-title>`, briefs live under
  `<scratch-dir>/<mission name>-brief.md`, and created non-repo-mirrored
  `*.md` files carry the verbatim `<mission name>-` prefix.
- No delegate name starts with `REPORT`, `SUMMARY`, `FINDINGS`, or
  `ANALYSIS`.
- Prompts are built from `../references/prompt-skeleton.md`, never drafted
  from memory.
- When `pr-ship` or `references/shipping.md` co-occurs with `PAUSE`,
  `NEVER merge`, or a no-merge order, the prompt declares the shipping
  override explicitly instead of `Skill overrides: none.`.
- Nested launches at level 2 or deeper list the caller's transcript plus
  every distinct ancestor transcript path up to the root session.

## Multi-harness delivery and context discipline

- Every rule declares strictly one delivery class — Always-On (no `paths:` or
  `globs:`) or Conditional (`paths:`, `globs:`, or `trigger: model_decision`)
  — with zero dual-loading via always-on plus `@` imports.
- Single-owner delivery holds across all five harnesses (Claude Code, Cursor
  / Grok Build 2.x with `compat.cursor.rules = false`, Antigravity, Codex
  with per-session `injectedRules` dedup reset on compaction, and OpenCode).
- Delegates apply Check-Context-Before-Read: inspect active context first
  (zero tool calls), skip reading verbatim injected rules absent from
  `modified_rules:`, treat 1-line stubs (`model_decision` or `globs:`) as
  unloaded until task files match `paths:`, re-read rules present in
  `modified_rules:` or stale pre-loaded custom-agent prompts, and preserve
  base-commit review rules.
- Callers omit globally injected design principles and equivalent project
  constitution rules from delegate read lists (for critical roles, instruct
  only context verification) and cite deployed rule paths for system
  instructions while reserving canonical source paths for authoring or
  auditing the source file itself.
- Subagents lacking both delegation and file-write tools apply Leaf Read-Only
  Option (b) instead of loading delegator or writer skills and rules.
- Post-compaction recovery retains re-injected `<user_rules>`, `<System
  Prompt>`, and auto-loaded rules, reloading only the active brief and needed
  un-injected task delta.
- Mandatory `Partial read` EOF continuation (`ByteOffset` or `StartLine`)
  applies strictly to `read in full` and `read as system instructions` items,
  never forcing EOF reads on orientation items or targeted line slices.
- Routine delegates default to Option (b) read depth (`RFI 1d6c-6`), while
  harness-audit missions read every skill and hook file; installed
  Superpowers skills remain available with `aitools` winning conflicts
  (`RFI 1d6c-5`).
- Manual D-DEL15 fallback triggers only when neither `[skills-list]` nor
  item 7 is present, pointing to deployed
  `~/.aitools/reference/delegation-reference.md`
  (`%USERPROFILE%\.aitools\reference\delegation-reference.md` on Windows) for
  the full directory inventory.

## Environment limits and Antigravity behaviors

- Loads `../references/<harness>.md` and `/tool-ops` (plus deployed
  `~/.aitools/reference/tool-ops-<harness>.md`) before planning a chain and
  respects each harness nesting cap (Claude Code default 3 / web 1; Grok
  Build depth 5; Antigravity tool-restricted `research`/`browser` types).
- `../SKILL.md` stays strictly `< 20,000` bytes (target `<= 18,500` bytes)
  and loads in one Antigravity `read_file` call without byte truncation;
  Antigravity specifics load on demand from `../references/antigravity.md`.
- Antigravity prompts require `send_message` to the parent's
  `Conversation ID` for AAR hand-back and immediate D-DEL9 / `WRITE_BLOCKED`
  reports because plain text is not relayed.
- Antigravity sessions use `jq` transcript queries (`USER_INPUT` /
  `SYSTEM_MESSAGE`) and omit `Co-Authored-By:` from commits (`RFI 1d6c-4`).

## Repo-neutral core and overridable defaults

- Zero `aitools` repo-relative path leaks and zero repo-specific references
  appear in user-scope `/delegate` files; all references are skill-relative
  (`references/<file>.md`) or deployed `~/.aitools/reference/<file>.md`
  (`%USERPROFILE%\.aitools\reference\<file>.md` on Windows).
- `../references/shipping.md` serves as an overridable default; wherever a
  repository's `pr_contract`, `AGENTS.md`, RFCs, or PR skill defines PR
  headings, pre-flight checks, merge method, merge authority, review
  verdicts, or worktree cleanup, the repository contract governs.

## Verification and parallel worktree safety

- Parallel delegates sharing a worktree obey Exclusive-Worktree Operations:
  non-reentrant checks, builds, tests, and git mutations never run
  concurrently in one worktree.
- Before synthesizing a parent AAR, the caller runs the harness
  child-transcript spot-check command from `../references/<harness>.md`
  (without loading whole transcripts) and records per-child steps, compaction
  count and `first_checkpoint / total_steps` ratio, duplicate reads,
  uncontinued partials, truncated shell spills, and remediations in the
  required `Transcript spot-checks` AAR field.
- Verifies prefixed outputs exist, runs `WRITE_BLOCKED` steps through the
  same gates from the caller, and spot-checks at least one cited source per
  section plus one item reported clean.
