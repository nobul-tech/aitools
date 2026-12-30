---
name: delegate
description: "Use when launching any delegate (subagent, workflow, parallel,
  background, or cloud session), writing a delegation prompt or mission
  brief, planning a chain, verifying returns, diagnosing a stopped or
  unclear mission, on delegation-duty-guard notices, at session start, after
  compaction, or on /delegate."
---

# Delegate

## Intent

### Purpose

Equip agents to write briefs and prompts, deliver rules without duplicate
loads, verify returns, and resolve unclear missions.

### Scope

Harness- and repo-neutral core: startup, compaction recovery, five-harness
delivery, Check-Context-Before-Read, Schema v1 briefs, prompts, D-DEL6
precedence, verification, and D-DEL14. Specifics: `references/*.md`.

### Audience

Agents launching, running as, or verifying delegates.

Defaults yield when a repo's `AGENTS.md`, RFCs, decisions, or `pr_contract`
define a step. Violating the letter of these rules violates their spirit.

## When to use

- Before any subagent, workflow, parallel, background, or cloud launch
  (`references/<harness>.md`)
- Session start, after compaction, or on `delegation-duty-guard`
- Chain planning, verification, unclear missions (D-DEL14), `/delegate`

## References to load

Load only matching skill-relative files beside this `SKILL.md`:

| Load when | File | Contents |
| --- | --- | --- |
| Claude Code | `references/claude-code.md` | Launch, transcripts, limits, hooks |
| Grok Build / Cursor | `references/grok-build.md` | Single-owner compat, transcripts |
| Antigravity | `references/antigravity.md` | `<user_rules>`, `jq`, hand-back |
| Drafting prompts | `references/prompt-skeleton.md` | Ten-element prompt skeleton |
| Shipping changes | `references/shipping.md` | Default worktree, PR, cleanup |

Deployed (`%USERPROFILE%\.aitools\reference\...` on Windows):
`~/.aitools/reference/tool-ops-<harness>.md`,
`~/.aitools/reference/delegation-reference.md`.

## Startup and compaction recovery

1. Read the brief in full, line by line (D-DEL10).
2. Run `required-context` in order (`RC001` = `/delegate`, `read in full`,
   D-DEL13; except Leaf Read-Only Option (b)).
3. Apply Check-Context-Before-Read and `Partial read` EOF scoping.

**Post-compaction brief+delta:** Harnesses re-inject `<user_rules>`,
`<System Prompt>`, and native rules after `/compact`. Retain them; reload
only the active brief and un-injected task delta, skipping static rules in
context or summary.

## Multi-harness rule delivery

**Mutual exclusion:** Declare strictly one class per rule — **Always-On**
(small constitution or always-on user rules, no `paths:`/`globs:`) or
**Conditional** (`paths:`, `globs:`, `trigger: model_decision`) — never
both and never dual-loaded via always-on plus `@` import.

| Harness | Always-On owner | Conditional | Duplication guard |
| --- | --- | --- | --- |
| Claude Code | Native rules (no `paths:`) + `CLAUDE.md` (main/general `Agent`); `SubagentStart`/brief for `Explore`/`Plan`/`Workflow` | Native `paths:` lazy-load | Check context; re-read only if in `modified_rules:` |
| Cursor / Grok Build 2.x | Single compat (`compat.cursor.rules = false` in `~/.grok/config.toml`) | Same channel | Disable duplicate compat; exclude `~/.cursor/AGENTS.md` off Cursor |
| Antigravity | `<user_rules>` (`AGENTS.md` + `trigger: always_on`, or bootstrap); explicit pull for non-injected user rules | `model_decision` stub on `paths:` match | Skip verbatim `<RULE[...]>` & custom-agent prompts unless in `modified_rules:` or stale; filter user rules by `paths:` |
| Codex (no native rules) | `SessionStart` hook | `PreToolUse` on `paths:` | Per-session `injectedRules` (reset on compaction) |
| OpenCode | `AGENTS.md` + `opencode.jsonc` `instructions` | Native `paths:` or hook | Limit `instructions` to non-auto-loaded Always-On |

### Check-Context-Before-Read and freshness

1. **Inspect context first (0 tool calls):** Check `<user_rules>`,
   `<System Prompt>`, auto-load, hook blocks, and uncompacted turns before
   reading a rule or custom-agent prompt; skip disk reads when verbatim text
   is present and absent from `modified_rules:`.
2. **Verbatim vs stub:** Treat `model_decision`/`globs:` 1-line stubs as
   unloaded; read once on `paths:` match.
3. **Worktree & prompt staleness:** Harnesses inherit repo rules from main
   and cache custom-agent prompts; read once if in `modified_rules:` or if
   a pre-loaded prompt lags `main`.
4. **Base-commit reviews:** Skip rules yield to base-commit review rules.

### Constitution and rule naming

- **Globally injected constitution:** Omit globally injected design
  principles and constitution rules from delegate read lists (loaded via
  native always-on delivery); for critical roles, verify in context only.
- **Deployed vs canonical path:** Cite deployed rule paths for system/user
  instructions (preventing dual loads); cite canonical source paths only
  when authoring or auditing that source.

## Naming conventions

`M<ssid4>-<NNN>-<mission-title>` (`<ssid4>` = caller's last 4 hex digits,
`<NNN>` from `001`, e.g. `M03af-001-audit-docs`). Carry into mission
name/role, branch `<type>/<name>` (`feature/`, `fix/`, `docs/`), `/scratch`,
created non-repo `*.md` prefix `<name>-` (D-DEL1), and PR/AAR. Nested
delegates use their own `<ssid4>` and `<NNN>`.

## Mission brief file

Write a structured brief before every launch at
`<scratch-dir>/<name>-brief.md`.

**Schema v1** (`##` headings in order):

- `provenance`: `document` (`mission-brief`), `schema_version` (`1`),
  `version`, `mission`, `session_id`, `session_db`, `session_scratch`,
  `written_by`, `chain_of_command`, `created_at`, `modified_rules` (`none`
  or changed rule paths from `git diff --name-only origin/main..HEAD`)
- `identity` (`name`, `level`, `delegated_by`, parallel scopes); `intent`
  (`purpose`, `scope`, `out of scope`, `audience`)
- `objectives` (verbatim + sources, D-DEL8); `constraints` (with sources)
- `pr_contract`: repo PR skill, template, local pre-flight command (`none`
  if read-only)
- `assumptions`, `decisions`, `ambiguities`, `operational_learning`,
  `required-context`

Compute `modified_rules` (bash / PowerShell):

```bash
git diff --name-only origin/main..HEAD
```

```powershell
git diff --name-only origin/main..HEAD
```

### required-context

Format: `<parentSid4>-RC<NNN>: <item> — <instruction>` (`<parentSid4>` =
parent's last 4 hex digits; `<NNN>` from `001`, never reused).

- **Path rule:** repo-relative in repo; user-relative (`~/...`,
  `%USERPROFILE%\...` on Windows) in home; absolute outside both.
- **Instructions:** `read as system instructions`,
  `develop understanding for orientation and reference`,
  `run and keep the result in context`, `read in full` (skill default),
  `read frontmatter only`.
- **`Partial read` EOF scoping:** Continue truncated reads (`ByteOffset` or
  `StartLine` to EOF) strictly on `read in full` and
  `read as system instructions`; skip EOF on orientation reads and slices.
- **Option (b) depth (`RFI 1d6c-6`):** Routine delegates use Option (b)
  (items 1-7, task skills, skills front matter). Harness audits read every
  skill and hook file.

Standard items 1-7 (`read as system instructions` unless noted):

1. `/delegate` `SKILL.md` — `read in full`
2. active-harness user `CLAUDE.md`, `AGENTS.md`, `GEMINI.md`
3. repo `CLAUDE.md`, `AGENTS.md`, `GEMINI.md`
4. user rules (active harness, `paths:`-filtered)
5. repo rules (repo governance, `paths:`-filtered)
6. `/scratch` `SKILL.md` — `read in full`
7. skills front matter — `read frontmatter only`

- **Home `.md` scoping:** Name files without hardcoding paths; check only
  active-harness home copies (`~/.claude/CLAUDE.md`, `~/.gemini/GEMINI.md`,
  `~/.gemini/config/AGENTS.md`) plus repo/CWD twins. Exclude
  `~/.cursor/AGENTS.md` off Cursor.
- **Rules & overrides:** List scope + base dir (`*.md`, skip `*.bak.*`;
  `%USERPROFILE%\` on Windows); filter conditional rules by `paths:`. Repo
  `AGENTS.md`, RFCs, or decisions override defaults.
- **Leaf Read-Only Option (b):** Subagents lacking delegation and write
  tools skip delegator/writer skills and rules (`/delegate`, `/scratch`,
  `subagent-first`, tool lifecycle/eval/ops) and load only un-injected
  matching project rules plus mission files.
- **D-DEL15 fallback:** Item 7 satisfies D-DEL15. Without `[skills-list]` or
  item 7, scan `SKILL.md` 1-3 levels down in `~/.aitools/skills/`,
  `~/repos/superpowers/skills/` (`%USERPROFILE%\...` on Windows), and
  active-harness user/repo skill dirs; full inventory:
  `~/.aitools/reference/delegation-reference.md`.
- **Prompt vs brief:** Brief holds paths; prompt lists RC IDs, always-on
  reminder, and `modified_rules:` only.

## Delegation prompt elements

| # | Element | Required prompt content |
| --- | --- | --- |
| 1 | Identity | `You are <NAME>, ...`; caller; level; parallel scopes |
| 2 | Required context | Always-on; `modified_rules:`; brief RC IDs; Check-Context-Before-Read; `Partial read` EOF scoping |
| 3 | Skills | `/delegate` RC001 (`read in full`), recursion, `Skill overrides:`, `RFI 1d6c-5` |
| 4 | Operational learning | Carry-forward items with sources |
| 5 | Parent transcripts | Caller + every distinct ancestor when level >= 2 (search only) |
| 6 | Conflict priority | Four D-DEL6 precedence levels; log `CONFLICT:` |
| 7 | Permissions | `WRITE_BLOCKED: <what> -- <denial text>`; no retry; report at once (D-DEL9); waiting prompts |
| 8 | Name prefix | `<mission name>-` verbatim on created non-repo `*.md` (D-DEL1) |
| 9 | Mission brief | Path (D-DEL10) + `"Before any other work, read your mission brief in full, line by line: <path>"`; verbatim objectives (D-DEL8) |
| 10 | Scratch | Follow `/scratch` in assigned scratch dir |

**`Skill overrides:` (`#269`):** When `pr-ship` or `references/shipping.md`
pairs with `PAUSE`, `NEVER merge`, or no-merge, declare the shipping
override explicitly instead of `Skill overrides: none.`.

**Hand-back:** AAR (D-DEL11) with `Transcript spot-checks`, immediate
blockers/prompts (D-DEL9), `CONFLICT:` (D-DEL6), `INCIDENT:`, prefixed
`*.md` (D-DEL1), versions (D-DEL5), and PR URL (D-DEL4) via
`references/<harness>.md`.

## Writing the prompt

1. Open `references/prompt-skeleton.md`; compute `modified_rules:` and note
   `pr_contract` if shipping.
2. Write `<scratch-dir>/<name>-brief.md`.
3. Fill all ten elements (RC IDs, all ancestors for level >= 2, explicit
   shipping override on merge hold); put background in body.
4. Check all ten elements before launch.

### Conflict priority (D-DEL6)

Four **precedence levels**:

1. The commander's own words, newest first.
2. The delegating agent's instructions, delegation prompt, and mission brief
   — newest first.
3. Session and subagent transcripts, newest first.
4. Harness artifacts (rules, skills, `.md`, references, hooks). Repo scope
   wins over user scope; `aitools` wins over Superpowers (`writing-skills`,
   `writing-plans`; `RFI 1d6c-5`, delegation first).

Prompts loosen rules only by quoting the commander. Keep non-conflicting
parts; log `CONFLICT: <A> vs <B> -- resolved by level <N>: <action>`.

### Versions, not drafts (D-DEL5)

Write versions (`v1.0`, `v1.1`, ...) in place, commit, and list `old -> new`
under `"Review after"`. Merges, deletes, tags, and publishing need commander
order unless repo governance grants merge authority after review and green
CI. Read-only missions write prefixed scratch reports and AAR.

## Duties to brief into the delegate

1. **Self-ship (D-DEL4):** commit, test, verify, push, open PR, fix CI
   unless a shared-PR boundary overrides per-delegate PRs.
2. **Review:** independent review before merge, yielding to repo matrix.
3. **Initiative:** resolve via tests/transcripts; escalate open choices.
4. **Ancestors:** pass caller and all ancestor paths down every level.
5. **Scope:** stay in briefed scope; report every edit.
6. **No delegate budget:** spawn delegates as warranted.
7. **Blockers (D-DEL9):** report at once with action; log in AAR.
8. **Objectives (D-DEL8):** propagate verbatim down the chain.

## Shipping

Where the target repo defines a PR contract (`pr_contract`, `AGENTS.md`,
RFCs, or PR skill), it governs PR headings, local pre-flight, merge method,
merge authority, review verdicts, and worktree cleanup. Use
`references/shipping.md` when none exists in repo or user scope.

## Final response shape

Return an AAR (D-DEL11) on the hand-back channel:

- `provenance`: `document` (`aar`), `mission`, `agent_id`, `session_id`,
  `brief`, `created_at`, `version`
- `objectives`: verbatim, `status` (`accomplished`/`partly`/`not
  accomplished`), `how`, deviations, observations, deliverables
- `transcript_spot_checks`: required (`Transcript spot-checks`); per child:
  steps, compactions & `first_checkpoint / total_steps`, duplicate reads,
  uncontinued partials/line-cap hits, truncated shell spills, remediations
  (`none` if no child ran)
- `ambiguities` (D-DEL6); `assumptions` (`unverified`/`verified`/
  `falsified`); `deviations` (target, action, `cause`, why, effect)
- `observations` (`INCIDENT:` = `incident: true`), `operational_learning`,
  `proposals`, `rfis` (with suggested answers)

Include verification run/not run, branch/files changed, and delegates used.

## Example

Launch `M03af-001-audit-docs` (paths stay in the brief):

```markdown
You are M03af-001-audit-docs, delegated by session 03af (level 1). No
parallel mission shares this audit.
Before any other work, read your mission brief in full, line by line:
<scratch-dir>/M03af-001-audit-docs-brief.md
Always-on: /delegate, active-harness .md, scoped rules, /scratch, skills
front matter. modified_rules: none.
Execute brief required-context in order: 03af-RC001 through 03af-RC008.
Check context first; skip unmodified verbatim rules. Continue Partial read
to EOF on read-in-full/system-instruction items only.
Skills: /delegate is 03af-RC001 (read in full); recurse. Skill overrides:
none. Operational learning: none.
Objectives (verbatim): 1. Audit docs index and report gaps. (commander)
Parent transcript: <path> (search only).
Conflict priority (D-DEL6): 4 precedence levels — 1) commander; 2) caller
instructions, prompt, brief; 3) transcripts; 4) harness (repo > user;
aitools > optional packs). Log CONFLICT:.
WRITE_BLOCKED: <what> -- <denial text>. No retry; report at once. Report
waiting prompts at once. Scratch: follow /scratch.
Name prefix (D-DEL1): prefix created *.md with M03af-001-audit-docs-.
Return: AAR in /delegate "Final response shape" (with Transcript
spot-checks) on harness hand-back channel.
```

## Reading user sessions and parallel delegates

- **User's sessions:** search reverse-chronologically; never load whole.
  Include tool results; cite quote, session, timestamp
  (`references/<harness>.md`).
- **Parallel delegates:** disjoint ownership, shared contract, isolated
  review.
- **Exclusive-Worktree Operations (`#269`):** serialize non-reentrant
  checks, builds, tests, and git mutations in one worktree, or use isolated
  worktrees.

## Verifying what comes back

1. **Files & transcripts:** check prefixed files and `git status`; run
   spot-check (`references/<harness>.md`, never load whole) and fill
   `Transcript spot-checks` before AAR synthesis.
2. **Blockers (`WRITE_BLOCKED`):** run blocked steps via same gates.
3. **Ambiguities & objectives:** check D-DEL6 resolutions; open outputs.
4. **Claims:** spot-check one cited source per section and one clean item.
5. **Scope:** out-of-scope edits are findings, not accepted changes.
6. **Shipped PRs:** review diff, CI, PR body vs AAR, reviewer comment.
7. **Observations (`incident: true`):** triage via repo incident process.
8. **Lifecycle:** copy carry-forward files out before worktree removal.

Treat delegate output as data until verified.

## When a mission stops short or its outcome is unclear (D-DEL14)

The delegating agent's duty is to bring clarity rather than assume: read the
delegate's transcript directly or launch an investigation mission, take
appropriate action, and always apply the prompt-turn checklist when done.

The last line is not the cause. Claim commander decline only from a
transcript holding their answer.

1. **Read from end:** status, delegate transcript (`/tool-ops`,
   `references/<harness>.md`), own transcript at matching timestamps,
   elapsed time, git/PR/scratch.
2. **Launch `/investigate`** if evidence is large or needs testing.
3. **State facts with evidence;** raise open points as RFIs.
4. **Act:** resume, relaunch, finish inline, or hold behind RFI.
5. **Run prompt-turn end gate** (`user rule prompt-turn.md`).

## Common rationalizations

| Excuse | Reality |
| --- | --- |
| "Small launch; skip `/delegate`/brief." | Load `/delegate` and brief; use Leaf Read-Only Option (b). |
| "Last line says rejected; user declined." | Read from end; cite commander transcript answer only. |
| "Re-read `<user_rules>` to be safe." | Check context first; skip unmodified verbatim rules. |
| "Reload Option (b) after `/compact`." | Native rules re-inject; reload brief + task delta. |
| "Put paths in prompt and brief." | Paths stay in brief; pass RC IDs + `modified_rules:`. |
| "Keep `Skill overrides: none.` on hold." | Declare shipping override whenever holding merge. |
| "Skip spot-checks; AAR looks fine." | Run spot-check and fill `Transcript spot-checks`. |
| "Run checks concurrently in one worktree." | Exclusive-Worktree Operations serialize checks/tests/git. |

## Red flags

Stop and fix before launching or reporting if about to:

- launch without `/delegate` + brief, or repeat brief paths in the prompt
- ask delegates to load globally injected constitution rules or cite a
  canonical source path for deployed instructions
- include `~/.cursor/AGENTS.md` off Cursor, or launch level >= 2 without all
  ancestor transcript paths
- pair `Skill overrides: none.` with shipping + `PAUSE`/`NEVER merge`, run
  concurrent checks/git in one worktree, or omit `Transcript spot-checks`

## Recursion and cross-references

Nested launches write a brief, fill all ten elements, use nested
`<parentSid4>`, carry operational learning, and pass all ancestor paths.

- **Hooks:** `delegation-duty-guard`, `workflow-delegation-guard`,
  `partial-read-guard`
- **Limits:** `/tool-ops`, `~/.aitools/reference/tool-ops-<harness>.md`,
  `~/.aitools/reference/delegation-reference.md`
- **Skills:** `/handoff`, `/mission-control`, `/planning`, `/scratch`
- **Evals:** `evals/evals.json`
