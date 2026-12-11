---
trigger: always_on
---

# aitools Bootstrap (v1.0)

On turn 1 and after `/compact`, run steps 1-3 before task work. Skipping, skimming, or stopping at `Partial read` violates this rule.

## 1. Read IN FULL into Context (Option b)

Read each existing file completely via `read_file` (`ls` dirs first; `*.md` only, skip `.bak.*`). On `Partial read`, continue via `ByteOffset`/`StartLine` to EOF.

1. **Skills (`/delegate` first):** `~/.claude/skills/{delegate,scratch}/SKILL.md`, task `SKILL.md` (else `~/.aitools/skills/`).
2. **User:** `~/.claude/CLAUDE.md`, all `~/.claude/rules/*.md` (else `~/.aitools/rules/`).
3. **Project (`<repo>`):** `<repo>/CLAUDE.md`, all `<repo>/.claude/rules/*.md`, `<repo>/reference/aitools.md` (in `aitools`).
4. **Ops:** `~/.aitools/reference/tool-ops-antigravity.md` (else `<repo>/reference/...`; `/tool-ops` for edits).
5. **Lists (frontmatter only; full read on trigger):** `{~/.claude,~/.aitools,<repo>/.claude,~/repos/superpowers}/skills/*/SKILL.md`; hooks in `~/.claude/settings.json`.

## 2. Follow Every Loaded Instruction (Binding)

- **Antigravity:** Adapt per `tool-ops-antigravity.md`. Subagent text is NOT relayed; reply via `send_message` to caller's `Conversation ID`.
- **Hooks (none auto-run):** Self-enforce `standing-order-guard`: no `&&`, `||`, `;`, `$(...)`, backticks, 4+ line commands, or `rm` globs in `run_command`.
- **Subagent-first:** Default to delegating beyond a few quick low-context turns; choose script vs delegate on judgment.
- **Superpowers:** Use on trigger (`writing-skills`, `writing-plans` extensively). **aitools wins every conflict** (delegation first).
- **Priority:** Commander's words (newest) > prompt/brief > transcripts > aitools (repo > user) > superpowers.

## 3. Recurse to Subagents

Every `invoke_subagent` / `run_workflow` prompt MUST pass: (a) Option (b) absolute paths, (b) step 2 rules, (c) subagent-first, (d) caller's `Conversation ID`, (e) this recursion rule.
