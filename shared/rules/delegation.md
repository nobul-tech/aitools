## Delegation Duty

### Intent

#### Purpose

Require `/delegate` before every launch and enforce standing invariants.

#### Scope

Five-harness trigger, invariants (D-DEL5, D-DEL6, D-DEL15, `RFI 1d6c-5`,
`RFI 1d6c-6`), and guard self-enforcement.

#### Audience

Every agent launching, running as, or verifying a delegate.

### Trigger directive: load /delegate (MUST)

A delegate sees none of the caller's conversation; accountability recurses.
Load `/delegate` before EVERY launch on all five harnesses: Claude Code
(`Agent`, `Workflow`), Grok Build (`Task`, `Execute`), Antigravity
(`invoke_subagent`, `run_workflow`, `swarm`), Codex (`spawn_agent`), OpenCode
(`subagent`). Also load for parallel/background/cloud sessions, verifying
returns, D-DEL14 unclear missions, at session start, after compaction, on
`delegation-duty-guard`, or `/delegate`. Pass this duty to every child.

### Standing invariants

- **Versions (D-DEL5)**: Write versions in place; list `old -> new` under
  "Review after". Merges, deletes, tags, and publishing need commander order.
- **Priority (D-DEL6 — 4 precedence levels)**: (1) Commander's words, newest
  first; (2) Delegating agent's instructions, prompt, and brief, newest first;
  (3) Session/subagent transcripts, newest first; (4) Harness artifacts — repo
  over user, `aitools` over Superpowers. Prompts never loosen rules without
  quoting the commander; log `CONFLICT:` in AAR.
- **Superpowers & depth (`RFI 1d6c-5`, `RFI 1d6c-6`)**: Use installed
  Superpowers (`writing-skills`, `writing-plans`), `aitools` winning conflicts.
  Routine delegates use Option (b); audits read every skill and hook.
- **Skills list (D-DEL15)**: `subagent-skills-list` injects `[skills-list]`;
  parent Option (b) satisfies D-DEL15. Without either, see `/delegate` and
  `~/.aitools/reference/delegation-reference.md`.
- **Self-enforce**: When hooks are absent or `observe`, self-enforce
  `standing-order-guard`, `delegation-duty-guard`, `glossary-skill-guard`,
  `sh-file-fixup`.

### Cross-references

- `/delegate`, user rule `subagent-first.md`,
  `~/.aitools/reference/delegation-reference.md`
