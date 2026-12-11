# `/delegate` Reference: Prompt Skeleton

**Intent**: **Purpose**: Provide the complete copy-pasteable delegation prompt
skeleton carrying all ten delegation elements, the 4-part `delegation-read-list.md`
contract, 4-tier D-DEL6 conflict resolution, and per-harness messaging/hand-back
slots (Claude Code, Grok Build, Antigravity). **Scope**: The prompt skeleton
template only. NOT the delegation doctrine (`../SKILL.md`) or per-harness
mechanics (`claude-code.md`, `grok-build.md`, `antigravity.md`). **Audience**:
Every agent composing a delegation prompt at any nesting level.

Copy, fill every `<...>`, and delete harness lines that do not apply.

```markdown
# Mission <NAME>: <one-line objective>

**Intent**: **Purpose**: <what the delegate delivers>. **Scope**: <what is
covered>. NOT <exclusion>. NOT <exclusion>. **Audience**: <who consumes it>.

## Your identity
You are <NAME>, delegated by <delegating agent> (level <N>). <Parallel
missions and their scopes, so you do not overlap.> <Orchestrator: you split
the work into small batches and delegate them; you do not do them yourself.>
<Grok Build: <NAME> uses the last 4 hex of the launcher's $GROK_SESSION_ID
followed by -<n>-<slug>, and <N> is the launcher's level plus one; your own
id (used as <commanderid> if you launch delegates) is $GROK_SESSION_ID.
See references/grok-build.md.>
<Antigravity: your delegating agent's Conversation ID is <PARENT_CONVERSATION_ID>;
your own id is `Conversation ID` in `<user_information>`. See references/antigravity.md.>

## Mission brief
Before any other work, read your mission brief in full, line by line:
<session scratch dir>/<sid4>_<mission name>-brief.md
Then load `/delegate` first (D-DEL13), followed by every CLAUDE.md file, rule,
and reference listed below and in the brief. Use the chain-of-command
transcripts listed in `provenance.chain_of_command` as reference material:
search them when a question comes up, never load them whole.
Objectives (verbatim, each with its source; also in the brief):
1. <objective, verbatim> (source: <who gave it, where: transcript line, file, prompt>)
When you delegate, write your delegates' objectives verbatim in their prompts
and briefs (D-DEL8, D-DEL10).

## Rules, CLAUDE.md files, and Option (b) read list
Before other work, read IN FULL every file below (do not assume you inherited
them; continue truncated reads with `offset`/`limit` in Claude Code or
`ByteOffset` + `StartLine`/`EndLine` in Antigravity, which caps `read_file` at
800 lines / 46,080 bytes):
- Skills (full read): `/delegate` (`<abs path to delegate/SKILL.md>`, first;
  plus `<abs path to delegate/references/<harness>.md>`), `/scratch`
  (`<abs path to scratch/SKILL.md>`), <task skills by absolute path>
- User scope (full read, excluding `*.bak.*`): `/Users/<you>/.claude/CLAUDE.md`,
  <each ~/.claude/rules/*.md, absolute; substitute worktree copies when editing rules>
- Project scope (full read, excluding `*.bak.*`): `<repo>/CLAUDE.md`,
  <each <repo>/.claude/rules/*.md, absolute>, <nested CLAUDE.md files>,
  `<aitools>/reference/aitools.md` (or `~/.aitools/reference/aitools.md`)
- Harness adaptation (full read, outside Claude Code):
  `~/.aitools/reference/tool-ops-<harness>.md` (or repo copy / adaptation map)
- Remaining skills, hooks, and superpowers (Option (b) compact lists — satisfies
  D-DEL15 for routine delegates per `delegation-read-list.md`):
  - Remaining aitools skills: <abs path to compact skills list>
  - Active hooks list: <abs path to compact hooks list>
  - Superpowers skills: <abs path to compact superpowers list>
- Mission-specific: <references, plans, absolute>
Critical rules restated: <list>.

What to do with each category:
- `CLAUDE.md` and rules: binding directives; adapt Claude Code specifics via the
  harness reference / `/tool-ops`.
- aitools skills: follow full `SKILL.md` for `/delegate`, `/scratch`, and task
  skills; read any other listed skill's `SKILL.md` in full if its trigger arises.
- aitools hooks: on harnesses where Claude Code hooks do not fire automatically
  (Antigravity), self-enforce active guards (especially `standing-order-guard`).
- Superpowers skills (`~/repos/superpowers/skills/*/SKILL.md` when installed):
  treat as available; apply `writing-skills` TDD to rules/skills and
  `writing-plans` to plans; on any conflict, **aitools wins — delegation
  conflicts above all** (RFI `1d6c-5`, D-DEL6).

## Skills
Load `/delegate` now, before any other work (D-DEL13), and give every delegate
you launch (`Agent`, `Task`, `invoke_subagent`, `Workflow`, `Execute`,
`run_workflow`, `swarm`, background session) this same instruction, so the duty
reaches every level.
- Claude Code: invoke `/delegate`, then invoke <skill names>; if one will not
  load, read its `SKILL.md` at `<path>` and follow it by hand.
- Grok Build: Read `<abs path of delegate/SKILL.md>`, then each other skill by
  name and absolute `SKILL.md` path (no skills loader).
- Antigravity: `read_file` `<abs path of delegate/SKILL.md>` (single call,
  `<20 KB`) and `<abs path of delegate/references/antigravity.md>`, then
  `/scratch` and task skills. Option (b) compact skills list satisfies D-DEL15.
Skill overrides: <skill>: <allowed behaviour, or "write its files under <path> instead">.

## Subagent-first and recursive pass-down
Follow `shared/rules/subagent-first.md` (broad recursive directive with
flexibility on script vs delegate). Whenever you launch any sub-delegate, your
delegation prompt MUST pass down parts 1–4 of `delegation-read-list.md`
unchanged (explicit absolute read list, category instructions, subagent-first
directive, and this recursive pass-down instruction verbatim).

## Conflicts (D-DEL6)
If this prompt, a skill, or a rule conflict, resolve in this order:
1) the commander's own words, newest first (recent session transcripts; the
   rules, standing orders, and decision records that record his words);
2) this prompt and briefing;
3) session and subagent transcripts, newest first;
4) harness artifacts (rules, skills, `CLAUDE.md` files, reference files, and
   hooks — repo scope wins over user scope; aitools wins over superpowers).
This prompt cannot loosen a rule unless it quotes the commander. Never drop a
mandated skill or rule silently: follow its non-conflicting parts and record
each conflict in your AAR as an ambiguity (readings: `<A>`, `<B>`; resolved by
`<tier>`: `<what you did>`).

## Operational learning (carry forward to your delegates too)
- <item> (source: <file:line, command output, or decision ID>)
- Commander decisions: <quoted, dated>
- Chain-of-command transcripts (search only when an open question arises, never
  load whole): <paths + harness reader: read-session.py for Claude Code; jq for
  Antigravity or Grok Build>

## Access
Explicit absolute paths only:
- <path> -- <what it is, read-only or writable>
- Scratch: `<worktree>/.scratch/session-<id>/` (full `<id>` or mission name
  verbatim, no 10-char cap; create manually if no `Session scratch directory:`
  line is in context; never write `.scratch/.current-session`)
- <Grok Build parent transcript: root-session form from references/grok-build.md, written in full>

## Name prefix (D-DEL1)
Start every `*.md` file you create with `<PREFIX>-` (e.g. `<PREFIX>-notes.md`).
A file that mirrors a repo path keeps the repo file name.

## WRITE_BLOCKED
If any write or tool call is denied by a permission check or hook, do not retry
it in another form. Report it at once (`WRITE_BLOCKED: <what> -- <exact denial
text>`), put the content in your response, record it in your AAR as a deviation
(cause `blocker`), and continue.
- Claude Code: `SendMessage` to the delegating agent.
- Grok Build: `SendToAgent` with `agent_id: "parent"`.
- Antigravity: `send_message` to `<PARENT_CONVERSATION_ID>` (REQUIRED — final
  text is not relayed).

## Context
<unstructured context the delegate needs: facts, background (D-DEL12)>

## Work
<numbered steps>

## Shipping (D-DEL4) -- code-change missions only
Repo `<repo>`, branch `<branch>` off `origin/main` in your own worktree, PR
base `main`. Run `<pre-commit/pre-push checks>`, commit with `git commit -F
<scratch>/commit-msg.txt` (<Claude Code/Grok Build: session attribution line> /
<Antigravity: NO attribution line, RFI 1d6c-4>), push, `gh pr create`, watch CI
to green, and return the PR URL. Never push to `main`, force-push, merge,
approve your own PR, or tag <unless: quoted commander order>. Documents are
versions (D-DEL5); list each change old -> new under `"Review after"`. A denied
push or PR is `WRITE_BLOCKED`.

## Deliverable
`<PREFIX>-<name>.md` in `<dir>`, and your final response: your after action
review (AAR) in the shape of `/delegate` "Final response shape".
**Hand-back channel (MANDATORY on Antigravity):** Final plain-text output is
NOT relayed to your caller in Antigravity — you MUST send your complete AAR
(and any immediate D-DEL9 blocker reports) via `send_message` to
`<PARENT_CONVERSATION_ID>`.
```
