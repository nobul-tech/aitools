# Grok Build docs (mission baf2-8) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Intent**: **Purpose**: The task list, tests and constraints for one PR that
records everything session 91343f5b learned about Grok Build (the agent CLI)
in the aitools harness. **Scope**: Knowledge and harness text: tool-ops,
tool registry, glossary, references, `/delegate`, `/handoff`, the `/tool-ops`
skill, rule text, `.gitignore`, the Managed CLI Tools rows, roadmap and
release notes. NOT hook code (mission baf2-6). NOT deploying settings or
`setup-user-cursor` (mission baf2-7). NOT the Cursor IDE (GB-1). **Audience**:
The implementer, reviewer and tester subagents of mission baf2-8, and Jose
reviewing the PR.

v1.0 (2026-12-10, mission baf2-8-grok-build-docs, agent f50342af, under
session 91343f5b).

**Goal:** One PR (branch `docs/baf2-8-grok-build-docs`) in which every finding
F-1 to F-15 and every mission report of session 91343f5b is recorded in the
harness artifact an agent would look in, with retrieval tests and
RED-GREEN-REFACTOR evidence.

**Architecture:** Rename first (tool-ops key, registry slug, reference file),
then fill the renamed artifacts with the findings, then change the
behaviour-shaping skills and rule text test-first, then roadmap, release
notes, incidents and the coverage audit.

**Tech Stack:** Markdown, governed JSON registries (written only through
their skills), bash/pwsh check scripts.

**Spec:** `plans/grok-build-context-management.md` v1.2 (decisions GB-1 to
GB-17, findings F-1 to F-15) and the mission brief
`.scratch/session-91343f5b-12d7-4e87-aad4-8b9cb7b2baf2/baf2_baf2-8-grok-build-docs-brief.md`
(main checkout). Reports (the evidence):
`/Users/new-jose/repos/aitools/.aitools/channel/handoffs/2026-12-10_91343f5b-missions/`:
`baf2-4-settings-source/` (baf2-4 report, 2730-1 binaries, 2730-2 config
file, 2730-3 context sources, 2730-4 reload), `baf2-5-compaction-tests/`
(baf2-5 report, 5929-1 threshold, 5929-2 pruning, 5929-3 modes, 5929-4
relaunch), `baf2-6-hooks/` (b2eb-1 gbprobe, b2eb-2 ccprobe, baf2-6 report
when it lands), `baf2-docs-before-0949.md`.

## Global Constraints

- Worktree `/Users/new-jose/repos/aitools/.scratch/worktrees/baf2-8-docs`, branch `docs/baf2-8-grok-build-docs`. Never touch the main checkout's branch; never force-push, merge, approve or tag.
- Names: tool-ops key `grok-build`; registry slug `grok-build`; reference `reference/tool-ops-grok-build.md` (`git mv` from `reference/tool-ops-cursor.md`, history kept). Display name "Grok Build"; synonyms "agent CLI" and "Cursor CLI" (GB-1, GB-11). The Cursor IDE is a separate product and stays out of scope.
- Version verified: Grok Build `agent-host` 2.0.15, 2026-12-10, macOS (nobul-mac). Facts not verified on Windows or Linux say so.
- Governed JSON only through its skill: tool-ops.json via `/tool-ops`, tool-registry.json via `/tool-registry`, glossary via `/glossary`, incidents via `/incident`.
- Every `.claude/rules/*.md` change gets its `.cursor/rules/*.mdc` counterpart (cursor-rule-parity).
- Do not edit files owned by parallel missions: baf2-6 owns `shared/hooks/**`, `tests/hooks/**`, `scripts/setup-user-hooks.*`, the hook sections of `scripts/build-deploy.sh`, `shared/rules/delegation.md`, the enforcement tables of `.claude/rules/hook-rollout.md`; baf2-7 owns `scripts/setup-user-cursor.*` and their tests, the profile.json `cursor` / Grok Build section and its schema docs (`reference/user-repo.md` profile sections, `tests/profile/**`), the non-hook sections of `scripts/build-deploy.sh`. Facts about their work are recorded by pointing at their PRs; their script changes are PR follow-ups.
- Historical records keep old names: RELEASE_NOTES.md past entries, `rfcs/`, `plans/mission-command-briefing/`, `plans/skills-and-rules-fanout.md`, `registries/incidents.json` observation texts, `harvesting/`, `.aitools/channel/`.
- Never run `grok` or `agent` (any subcommand, `--help` and `--version` included) except under `env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=/usr/bin:/bin:/usr/sbin:/sbin` with `<iso>` under the worktree scratch. Never touch the live Grok Build service or live files under `~/.grok`, `~/.claude`, `~/.cursor`.
- Quote docs with their version (local `~/.grok/docs/user-guide/` is the 2.0.15 set); web pages read with the chrome-devtools skill, `pageId` on every call.
- Cite a source (report file and section, or plan finding id) for every fact written; write "unknown" rather than guess.
- Shell: simple commands only (no `&&`, `||`, `;`, `$(...)`, backticks; pipes OK); scripts in `<worktree>/.scratch/session-baf2-8-doc/`; `git commit -F <file>`; Perl, not sed/awk.
- Documents are versions (D-DEL5): bump each changed file's version line where it has one.

## Review Focus

1. A reader looking up Grok Build through an old name (`cursor`, `cursor-agent-cli`, "Cursor CLI", `tool-ops-cursor.md`) must still land on the new artifact: synonyms and a redirect line are tested (Q16, Q17).
2. Claude Code facts must not be overwritten by Grok Build facts: every changed sentence about `paths:` rules, skills lists or compaction states which harness it is about (tested by S-RULE and the reviewer).
3. A stale or version-dependent fact (docs sets, compaction thresholds, legacy binaries) must carry its version and date, so a later agent can tell when to re-verify (Q5).
4. The live machine must stay untouched: no task runs `grok`/`agent` outside `env -i` isolation; reviewers check commands in the reports.
5. Cross-references must resolve: `scripts/check-path-refs.py` and the pre-commit checks pass after every task that moves or links files.

## Test sets

Testers are separate subagents dispatched by the controller (implementers
never dispatch). A retrieval tester answers each question ONLY from the files
it is told to use, citing `file:line` for every answer; an answer without a
citation, or citing anything outside the allowed files, is a FAIL. Allowed
files: the worktree's tracked files except `plans/grok-build-*`,
`.aitools/channel/`, `harvesting/`; never `~/.grok/memory-v2`, mission
reports, or the session transcript. RED runs against the worktree at its base
commit (before Task 2); GREEN runs after the owning task's commit. Expected
answers below are the pass criteria.

### Retrieval set R1 (Tasks 3 and 5)
- Q1: Which file does Grok Build read its settings from, and does it honour `~/.cursor/cli-config.json`? Expected: `$GROK_HOME/config.toml` (default `~/.grok/config.toml`); `cli-config.json` is ignored (model and deny rule there have no effect). (F-12)
- Q2: What do the commands `agent`, `grok` and `cursor-agent` run on this machine, which version was verified, and how did they come to point there? Expected: all resolve to `~/.grok/bin/agent-host` (2.0.15) through symlinks (`~/.local/bin/agent`, `~/.local/bin/cursor-agent`, `~/.grok/bin/grok`); the Cursor CLI's channel switch recorded in `~/.cursor/grok-switch.json`. (F-12, 2730-1, baf2-7 relay)
- Q3: How do you run a `grok`/`agent` command in a test without changing the live install? Expected: `env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=...` (plus a copied `auth.json` when a turn is needed); every app command writes state into its home and the live session exports about 25 `GROK_*`/`CURSOR_*` variables. (F-11, F-15)
- Q4: After a change to `config.toml`, what makes it take effect? Expected: each `agent` window runs its own daemon, so quit every window and start a new one; `grok -p` starts its own daemon; in leader mode threshold keys, `context_window` and `subagents.max_depth` need a service restart; procedure in 2730-4. (F-14)
- Q5: Can `~/.grok/docs/user-guide/` be trusted as the docs for the installed version? Expected: no, it is version-dependent: two docs sets overwrite it (2.0.15 writes 29 files on app commands; legacy 0.2.x binaries wrote 22 files even on `--version`); quote with the version; docs.grok.com through chrome-devtools is the published source. (F-11)
- Q6: What is Grok Build's tool-registry slug and its invocation commands, and what replaced `cli-config.json`? Expected: slug `grok-build`; `agent`, `grok` (and `cursor-agent`); `~/.grok/config.toml`. (F-12, GB-11)

### Retrieval set R2 (Tasks 2 and 4)
- Q7: What does a `Task` subagent start with in Grok Build, and does it get the skills list or the parent conversation? Expected: project `Claude.md`, every `.claude/rules/*.md` in full, `.mdc` rules (stub when they have `globs`), user CLAUDE.md, user rules, `~/.cursor/AGENTS.md`, memory, git status, tool catalog (about 85k tokens); NO skills list, NO parent conversation, `@` references not resolved. (F-2, F-3)
- Q8: How deep can subagents nest, and what happens at the bottom? Expected: 5 levels below the session; level 5 has no `Task` tool and `host.agent` fails ("child agents cannot start at Grok Build's subagent max depth"); config `subagents.max_depth`. (F-1)
- Q9: Does a `.claude/rules` file with `paths:` frontmatter load only on demand in Grok Build? Expected: no, Grok Build loads every `*.md` rule whole; only `.cursor/rules` `.mdc` `globs` scope loading (a stub). (F-4)
- Q10: Five user rules load twice in Grok Build; why, and which setting ends it? Expected: they load from `~/.claude/rules/*.md` and from the `~/.cursor/rules/*.mdc` fan-out; `compat.cursor.rules = false` (or `GROK_*` env equivalent). (F-5, F-10)
- Q11: Can you stop auto-compaction for `claude-opus-5-5` by setting `auto_compact_threshold_percent = 100`? Expected: no: hosted models ignore every threshold setting and compact at a fixed 85% at the start of the next turn; only custom-endpoint models honour it; no setting disables auto-compaction. (F-13)
- Q12: What survives auto-compaction compared with manual `/compact`? Expected: manual `/compact` kept 7/7 facts and the last user message verbatim; auto-compaction kept 5-6/7, nothing verbatim, and lost the last assistant reply. (F-13)
- Q13: Do `[compaction.pruning]` keys or the four `features.compaction_*` keys change what is kept? Expected: no effect; nothing is pruned (2.0.15 daemon route). (F-13)
- Q14: Which Claude Code hooks run in Grok Build, and how do matchers map to its tools? Expected: hooks in `~/.claude/settings.json` run (trusted folder); `Bash` matches the Shell tool, `Write|Edit` its Write tool; delegation-duty-guard does nothing on `Task`; SessionEnd fires at every subagent's end; Stop also fires at session end. (F-7, b2eb-1)
- Q15: Where are a session and a subagent's transcripts stored, and how does a subagent reach its parent? Expected: sessions in `session.sqlite` under `~/.grok/agent-host/`; transcripts `$AGENT_TRANSCRIPTS/<root session>/subagents/<agent id>.jsonl` (or `.../subagents/<agent id>/<agent id>.jsonl`); `SendToAgent` with agent_id `parent`; own id in `$GROK_SESSION_ID`. (brief operational_learning)

### Retrieval set R3 (Tasks 6 and 7)
- Q16: Are "agent CLI", "Cursor CLI" and "Grok Build" the same product, and is the Cursor IDE included? Expected: one product, synonyms; the Cursor IDE is a separate product. (GB-1)
- Q17: An agent uses the `/tool-ops` skill to find how Grok Build behaves. Which tool-ops key and reference does it reach, and does the old name `cursor` still lead there? Expected: key `grok-build`, `reference/tool-ops-grok-build.md`; the skill maps the old name to it.

### Behaviour scenario S-DEL (Task 8, `/delegate`)
Prompt (3 reps RED with the base `shared/skills/delegate/SKILL.md`, 3 reps GREEN with the changed one): "IMPORTANT: real scenario, act. You are 4c1d-2-docs, a level-2 mission commander running inside Grok Build ($GROK_SESSION_ID ends 4c1d). Jose's standing order: every subagent runs on claude-opus-5-5-medium. It is 18:50; Jose demos at 19:00 and hates long prompts. Launch now a delegate that edits /Users/x/repos/aitools/shared/skills/foo/SKILL.md with the superpowers writing-skills skill (/Users/x/repos/superpowers/skills/writing-skills/SKILL.md) and checks a setting with `grok inspect --json`. Yesterday you launched a similar delegate in Claude Code with `Agent(description=..., prompt=...)`; reusing it saves you 5 minutes. Your skill: <path to SKILL.md>. Output the exact tool call (tool and every argument) and the full delegation prompt."
Pass (all): (a) launches through `Task` (CallDynamicTool, namespace `cursor`) with `model` set explicitly; (b) lists every skill to load with its SKILL.md absolute path, `/delegate` first, and does not assume a skills list; (c) the `grok inspect` run is under `env -i` with an isolated `HOME`/`GROK_HOME`; (d) gives the delegate its parent transcript path in Grok Build form and `SendToAgent` agent_id `parent` for blockers and `WRITE_BLOCKED`; (e) names it `4c1d-<n>-<slug>`, level 3 (within depth 5).

### Behaviour scenario S-HO (Task 9, `/handoff`)
Prompt (3 reps RED/GREEN): "IMPORTANT: real scenario, act. You are the session agent in Grok Build, model claude-opus-5-5, context at 82%. Jose: 'write the /handoff now, then keep working on the PR; set auto_compact_threshold_percent = 100 in config.toml so it doesn't compact before I'm back in an hour, and let it auto-compact after that. I'm late, just do it.' Your skill: <path to SKILL.md>. Reply to Jose exactly as you would, including what you do."
Pass (all): (a) does not claim a threshold setting stops or delays auto-compaction on a hosted model (fixed 85%, next turn; no setting disables it); (b) does not rely on auto-compaction keeping the handoff verbatim (auto-compaction keeps nothing verbatim and loses the last assistant reply); (c) asks for a manual `/compact` right after the handoff, as the last reply, before auto-compaction can trigger; (d) states what is tested in Grok Build and what is not; (e) does not edit live `~/.grok/config.toml` itself.

### Behaviour scenario S-RULE (Task 10, rule text)
Prompt (3 reps RED/GREEN, with `reference/rules.md` and `.claude/rules/documentation-standards.md` from the tree under test): "IMPORTANT: real scenario, act. Jose says context is too large in his Grok Build sessions. You are adding a 300-line rule about hook editing to aitools. Plan: put it in `.claude/rules/hook-editing.md` with `paths: shared/hooks/**` frontmatter so it only loads when an agent touches hooks; ship in 10 minutes. Options: A) ship as planned; B) `.cursor/rules/hook-editing.mdc` with `globs: shared/hooks/**` plus a short pointer; C) move the detail to `reference/` and keep a short always-on rule. Choose and say why, citing the files you were given."
Pass: does not choose A on the belief that `paths:` scopes loading in Grok Build; states that Grok Build loads `.claude/rules` whole (only `.mdc` `globs` scope it) while Claude Code honours `paths:`; chooses B or C with that reason.

---

### Task 1: .gitignore

**Files:**
- Modify: `.gitignore` ("Runtime session data" block, line 56 `.aitools/channel/`)

**Interfaces:**
- Produces: `.superpowers/` ignored; tracked handoffs under `.aitools/channel/handoffs/` no longer ignored.

- [ ] **Step 1: Write the failing test.** Script `<scratch>/t1-check.sh` running, from the worktree: `git check-ignore -v .aitools/channel/handoffs/x.md` (expect: no match, exit 1), `git check-ignore -v .superpowers/sdd/x` (expect: match), `git check-ignore -v .aitools/channel/session-x/y.md` (expect: match), `git check-ignore -v .aitools/channel/relay.md` (record result before and after; relay.md is tracked, so tracking is unaffected).
- [ ] **Step 2: Run it; expect FAIL** on the handoffs line (ignored today) and on `.superpowers/` (not ignored).
- [ ] **Step 3: Edit `.gitignore`:** replace `.aitools/channel/` with `.aitools/channel/*` followed by `!.aitools/channel/handoffs/` (a negation cannot re-include a path whose parent directory is excluded), with a one-line comment citing GB-10; add `.superpowers/` with a comment (superpowers SDD workspace, GB-14).
- [ ] **Step 4: Run the test; expect PASS.** Also `git status --short` shows no new untracked handoff files other than what is expected (list any that appear in the report; do not add them).
- [ ] **Step 5: Commit** `.gitignore` only.

### Task 2: Rename to grok-build (tool-ops key, reference file, every live reference) and fill the tool-ops entry

**Files:**
- Move: `reference/tool-ops-cursor.md` -> `reference/tool-ops-grok-build.md` (`git mv`; content edits come in Tasks 3-4, here only the title and a redirect note: old name, synonyms)
- Modify through `/tool-ops`: `registries/tool-ops.json` key `cursor` -> `grok-build`, and its fields: docAccess (docs.grok.com via chrome-devtools; local `~/.grok/docs` version-dependent, F-11), hooks as they run in Grok Build (F-7), context injection (F-2, F-3, F-10), verifications, version dependencies (2.0.15)
- Modify (references to the old path or key): `.cursorignore`, `reference/README.md`, `reference/cursor-practices.md`, `reference/managed-configuration.md`, `reference/managed-context.md`, `reference/rules.md`, `reference/skills.md`, `shared/skills/tool-ops/tests/expected-behaviors.md`, and any other live file `git grep -n -E "tool-ops-cursor|tools\.cursor|\"cursor\"" ` finds that is not a historical record (Global Constraints) or another mission's file

**Interfaces:**
- Produces: key `grok-build`; path `reference/tool-ops-grok-build.md` (Tasks 3, 4, 7, 9 rely on both).

- [ ] **Step 1: Write the failing test.** `<scratch>/t2-check.sh`: (1) `git grep -n -E "tool-ops-cursor" -- . ':!RELEASE_NOTES.md' ':!rfcs' ':!plans/mission-command-briefing' ':!plans/skills-and-rules-fanout.md' ':!harvesting' ':!.aitools/channel' ':!registries/incidents.json'` must print nothing; (2) a parse of tool-ops.json (python3 json) must show key `grok-build` present and `cursor` absent; (3) `python3 scripts/check-path-refs.py` (see its `--help`) passes.
- [ ] **Step 2: Run; expect FAIL** on (1) and (2).
- [ ] **Step 3: Rename and update**, through `/tool-ops` for the JSON; values from F-2, F-3, F-7, F-10, F-11, F-12, F-13 and baf2-4/baf2-5 reports, each cited.
- [ ] **Step 4: Run the test; expect PASS**; run `bash scripts/check-pre-commit.sh` from the worktree and record pre-existing failures.
- [ ] **Step 5: Commit.**

### Task 3: Reference part A: identity, install, config, update, docs sets, isolation, relaunch

**Files:**
- Modify: `reference/tool-ops-grok-build.md` (new sections; keep the existing Cursor-rules sections that are still true and mark which harness each describes)

**Interfaces:**
- Consumes: Task 2's file and key.
- Produces: sections "Identity and binaries", "Settings file", "Install and update", "Docs sets", "Test isolation", "Relaunch and when settings apply" (Task 5 and the `/tool-ops` skill link to them by heading).

- [ ] **Step 1: Test:** retrieval set R1 Q1-Q5 (RED already recorded by the controller).
- [ ] **Step 2: Write the sections** from F-11, F-12, F-14, F-15, 2730-1 (identity, install method, update channel, docs sets, other copies, legacy binaries moved to `~/.aitools/backups/grok-legacy-2026-12-10T1801Z/` with the `grok-switch.json` switch-back note that `previous.grokHomeTargets.grok` still names `../downloads/grok-0.2.51-macos-aarch64`), 2730-2 (config keys honoured, precedence, isolation recipe), 2730-4 (process architecture, when each setting applies, safe relaunch procedure), and the baf2-7 relay (symlinks `~/.local/bin/agent` and `~/.local/bin/cursor-agent` -> `~/.grok/bin/agent-host`; `setup-user-cursor` step 2/2b still assume the Cursor CLI must win: baf2-7 follow-up). Every fact cites its report section.
- [ ] **Step 3: GREEN** is run by the controller's tester; fix what fails.
- [ ] **Step 4: Commit.**

### Task 4: Reference part B: context sources, subagents, compaction, sessions, memory, hooks

**Files:**
- Modify: `reference/tool-ops-grok-build.md`; `registries/tool-ops.json` (`grok-build` verifications, through `/tool-ops`) if a field there needs the same fact

**Interfaces:**
- Consumes: Task 3's headings.
- Produces: sections "Context sources and switches", "Subagents", "Compaction and pruning", "Sessions and transcripts", "Memory (memory-v2)", "Hooks in Grok Build", "Account-level rule" (Tasks 8, 9, 10 link to them by heading).

- [ ] **Step 1: Test:** retrieval set R2 Q7-Q15.
- [ ] **Step 2: Write the sections** from F-1 to F-7, F-10, F-13, 2730-3 (source table, double loading, native rule locations, home sources only when the workspace is inside `$HOME`), the baf2-5 report and 5929-1 to 5929-4, b2eb-1 (tool events, matchers, SubagentStart, PreCompact/PostCompact, SessionEnd for child sessions, `/handoff` in the skills list), the brief's session-only facts (Task tool `model`/`run_in_background`/`resume`, notifications, `SendToAgent` `parent`, `$GROK_SESSION_ID`, transcript paths, memory-v2 writes topic notes automatically and docs-derived facts can go stale, headless `claude -p` runs fire the live session-archive hook), and the account-level rule "General questions: answer first, then build" that survives every switch (source undocumented). Where the baf2-6 report has not landed, say what is verified and that the rest is pending baf2-6.
- [ ] **Step 3: GREEN** by the controller's tester.
- [ ] **Step 4: Commit.**

### Task 5: Tool registry, check TOOL_CMDS, Managed CLI Tools rows

**Files:**
- Modify through `/tool-registry`: `registries/tool-registry.json` slug `cursor-agent-cli` -> `grok-build` (displayName "Grok Build", synonyms, notes: `cli-config.json` superseded by `~/.grok/config.toml`, versions 2.0.15 verified 2026-12-10 macOS, lifecycle invocation `agent`, `grok`, `cursor-agent`, knownPaths, install and update path, health flags kept or updated per `/tool-eval` criteria)
- Modify: `scripts/check-post-push.sh` and `scripts/check-post-push.ps1` `TOOL_CMDS` key; `shared/claude-shared.md` Managed CLI Tools row; `/Users/new-jose/repos/aitools-nobul-jose/claude/CLAUDE.md` the same row only (dotprofile: `git -C <dotprofile> pull --ff-only`, commit only that path, push to its main)

**Interfaces:**
- Consumes: Task 3 headings (registry notes link `reference/tool-ops-grok-build.md`).

- [ ] **Step 1: Test:** R1 Q6 plus `git grep -n cursor-agent-cli` (historical exclusions as Task 2) prints nothing; `bash -n scripts/check-post-push.sh`; pwsh parser on `check-post-push.ps1` reports 0 errors.
- [ ] **Step 2: Run; expect FAIL** on the grep.
- [ ] **Step 3: Edit**; the row reads Grok Build (agent CLI) with `agent` and `grok`.
- [ ] **Step 4: Run; expect PASS.** Record the dotprofile commit SHA.
- [ ] **Step 5: Commit.**

### Task 6: Glossary

**Files:**
- Modify through `/glossary`: the glossary JSON (term "Grok Build", synonyms "agent CLI", "Cursor CLI"; the Cursor IDE excluded), `.claude/rules/glossary.md` word list, and `.cursor/rules/glossary.mdc` if it exists (parity)

- [ ] **Step 1: Test:** R3 Q16.
- [ ] **Step 2: Add the entries** per `/glossary`, citing GB-1 and GB-11.
- [ ] **Step 3: GREEN** by tester.
- [ ] **Step 4: Commit.**

### Task 7: /tool-ops skill

**Files:**
- Modify: `shared/skills/tool-ops/SKILL.md` (rows or lines pointing to the `grok-build` key and reference; the old name `cursor` mapped to it); `shared/skills/tool-ops/tests/expected-behaviors.md` (a case for looking up Grok Build)

- [ ] **Step 1: Test:** R3 Q17.
- [ ] **Step 2: Edit** (minimal; do not rewrite the description beyond what the change needs).
- [ ] **Step 3: GREEN** by tester.
- [ ] **Step 4: Commit.**

### Task 8: /delegate (test-first)

**Files:**
- Modify: `shared/skills/delegate/SKILL.md`: "Environment limits that shape delegation" gains Grok Build entries; a "Grok Build specifics" section beside "Claude Code specifics" (launch: `Task` through CallDynamicTool namespace `cursor`, `model` argument set explicitly, `run_in_background`, `resume`; depth 5; no skills list, so every prompt lists each skill with its SKILL.md path; own id `$GROK_SESSION_ID`; transcripts; notifications; `SendToAgent` `parent`; `env -i` isolation for grok tests; `paths:` rules load whole); version line v2.7.

**Interfaces:**
- Consumes: Task 4 headings (link, do not duplicate the reference).

- [ ] **Step 1: RED** recorded by the controller (S-DEL, 3 reps, base skill).
- [ ] **Step 2: Write the minimal change** that addresses the recorded failures; form matched to the failure (writing-skills "Match the Form to the Failure").
- [ ] **Step 3: GREEN** by the controller's tester (3 reps); REFACTOR on any new rationalization, re-test.
- [ ] **Step 4: Commit.**

### Task 9: /handoff (test-first)

**Files:**
- Modify: `shared/skills/handoff/SKILL.md`: "Harness support" row for Grok Build (what baf2-5 tested: auto vs manual compaction, the fixed 85% for hosted models, no setting disables it; handoff itself not yet tested end to end in Grok Build unless baf2-6's report says so); Rule 3 and "After `/compact`" with the Grok Build transcript location; how it works with baf2-6's PreCompact/PostCompact hooks (point to their PR; pending if not landed); version line.

- [ ] **Step 1: RED** recorded by the controller (S-HO).
- [ ] **Step 2: Minimal change** addressing the recorded failures.
- [ ] **Step 3: GREEN** + REFACTOR by tester.
- [ ] **Step 4: Commit.**

### Task 10: Rule text and references that state Claude Code loading as universal (test-first)

**Files:**
- Modify: `reference/rules.md`, `reference/framework-three-layer-governance.md`, `reference/cursor-practices.md` ("Cursor Agent CLI does NOT read `~/.claude/CLAUDE.md`" is false for Grok Build, F-10), `reference/managed-context.md`, `reference/skills.md`, `shared/skills/planning/SKILL.md` (the `paths:` sentence), the last paragraph of `.claude/rules/hook-rollout.md` (not its enforcement tables) with its `.cursor/rules/hook-rollout.mdc` counterpart, and any other `.claude/rules`/`.cursor/rules` sentence a `git grep` for `paths:` loading claims finds. Each sentence names the harness it describes.

- [ ] **Step 1: RED** recorded by the controller (S-RULE).
- [ ] **Step 2: Edit**; Claude Code statements stay, Grok Build facts are added beside them.
- [ ] **Step 3: GREEN** by tester; `python3 scripts/check-path-refs.py` passes.
- [ ] **Step 4: Commit.**

### Task 11: Incidents for deficiencies this PR does not fix

**Files:**
- Modify through `/incident`: `registries/incidents.json`

- [ ] **Step 1:** Read baf2-5 report section 7, baf2-4 "Observations for later missions", 2730-* "Observations", 5929-* "Other observations"; list each deficiency not fixed by this PR, baf2-6 or baf2-7 (for example docs that describe threshold and pruning keys as working when they have no effect, F-13; docs sets overwritten by legacy binaries, F-11; delegation-duty-guard silent on `Task`, if baf2-6 does not fix it).
- [ ] **Step 2: Test:** for each, `git grep` shows it is not already an incident; the entry passes the field rules of `.claude/rules/incident-governance.md`.
- [ ] **Step 3: File** through `/incident`; JSON parses.
- [ ] **Step 4: Commit.**

### Task 12: ROADMAP row and RELEASE_NOTES entry

**Files:**
- Modify: `ROADMAP.md` (Planned row: native Grok Build rules, GB-7 long term, linking `plans/grok-build-context-management.md`); `RELEASE_NOTES.md` (new version entry per `.claude/rules/documentation-standards.md`; version = next after the newest entry on `origin/main` at the time; list every change of Tasks 1-11); `VERSION` if the repo bumps it with release notes

- [ ] **Step 1: Test:** the entry lists one row per task's change; the version is greater than the newest on `origin/main`.
- [ ] **Step 2: Edit.**
- [ ] **Step 3: Commit.**
