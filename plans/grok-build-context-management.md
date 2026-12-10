# Grok Build context management: compaction, pruning, subagent context, hooks

**Intent**: **Purpose**: Carry the commander's decisions, the verified
findings and the mission structure for giving Grok Build (the agent CLI)
maximum-fidelity context management: compaction and pruning settings managed
from `profile.json`, hooks that work under Grok Build's tool names, a
SubagentStart hook that injects the skills list, and `/handoff` wired to
compaction. **Scope**: Decisions, findings, missions, safety constraints and
open questions for this work. NOT the Cursor IDE (out of scope, commander
2026-12-10). NOT the per-tool operational knowledge itself (`/tool-ops`
skill, written by mission baf2-8). **Audience**: The session commander, the
mission commanders and their delegates, and the commander reviewing the work.

v1.6 (2026-12-10): Jose, 13:20: proceed with the resumes and the independent review. baf2-9 reviews PR #205; baf2-10 resumes the profile deploy from Task 3; baf2-11 resumes the docs branch. The Opus commanders were told to stop.
v1.5 (2026-12-10): GB-24 (Jose, 11:43): new subagents on `grok-4.7-high`.
v1.4 (2026-12-10): GB-23 (Jose, 11:41); RFI baf2-11 closed.
v1.3 (2026-12-10): decisions GB-18 to GB-22 (Jose, 11:31); RFI baf2-10 closed.
v1.2 (2026-12-10, session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2, sid4 `baf2`):
decisions GB-9 to GB-17; findings F-7, F-8, F-10, F-11 updated with test
results, F-12 to F-15 added; missions baf2-7 and baf2-8 launched. v1.1:
GB-7, GB-8, F-10, F-11. v1.0: same day.

## Commander decisions (2026-12-10, verbatim)

| ID | Question | Commander's answer (verbatim) |
|----|----------|-------------------------------|
| GB-1 | Which product to test and manage | "agent cli is now grok build.  they are synonymous.  the IDE is its own thing we are not touching that.  so grok build/agent cli only.  tool-ops / tool-registry and our governed vocabulary should document this" |
| GB-2 | Which settings file | "the settings file for grok build / agent-cli .  is cli-config.json still supported? it might be deprecated.  idk. or config.toml maybe is for the old grok? test/verify and check official docs" |
| GB-3 | Target context profile | "max fidelity and control.  thresholds at 100% if it disables auto compact.  test it.  for compaction we may want to use pre/post hooks for our /handoff skill (idk if we have it available for cursor.  we should)" |
| GB-4 | Managed-tool onboarding | "agent cli has been a managed tool and it has become grok build by name so its just part of our tool lifecycle management" |
| GB-5 | How delegates get the skills list | "hook that computes and gathers the skills list dynamically through iteration.  rule should mention hook and what it does and if nothing was injected ask agent to gather skills list into context by giving it path of harness and repo skills directories" |
| GB-6 | How to run the work | "run all of this as missions and have the mission commanders use subagent-driven execution.  since we dont have hooks for skills today the delegatino prompts must include explicit instructions of all skills." |
| GB-7 | Which rules source Grok Build should stop loading (the five user rules load twice, F-5) | "turn off cursor rules for now, long term i want to support agent cli with native cursor rules and not depend on claude code rules" |
| GB-8 | Legacy Grok binaries in `~/.grok/downloads` (RFI baf2-5) | "yes" (to: move them to a dated backup folder outside `~/.grok` once baf2-4 no longer needs them). Done 10:01: `~/.aitools/backups/grok-legacy-2026-12-10T1801Z/` |
| GB-9 | Documentation mission's order | "re-read everything you have in context and create and document everything you have through a mission.  its deliverables should be a PR that includes all edits and new artifacts we need to create for agent cli/grok build tool operations.  use /tool-ops and /tool-registry as needed and have the mission do it as well. use and have your delegates use the superpower skills located here: /Users/new-jose/repos/superpowers/skills especially the writing skills when creating and modifying harness artifacts.  there is also a planning skill that looks useful. use any and all." |
| GB-10 | Its PR scope | "1) a" (all knowledge and harness text: tool-ops, tool registry, glossary, reference, `/delegate`, `/handoff`, the `/tool-ops` skill, rule text, `.gitignore`; baf2-6 hooks and baf2-7 deploy stay separate PRs) |
| GB-11 | Naming | "2) a" (rename to `grok-build` everywhere, `git mv` the reference file; "agent CLI" and "Cursor CLI" recorded as synonyms) |
| GB-12 | When it starts | "3) a" (now, from the reports on disk; later reports folded in before the PR) |
| GB-13 | superpowers writing-skills test-first | "4) a" (full RED-GREEN-REFACTOR for behaviour-shaping skill and rule edits: `/delegate`, `/handoff`, rule text; retrieval tests for reference and registry content) |
| GB-14 | superpowers vs aitools conflicts | "5) aitools" (aitools rules win: RFIs are surfaced but do not block, rulings logged; plans go in `plans/`; `.superpowers/` gitignored in the PR; superpowers' implement-and-review loop used inside a mission) |
| GB-15 | Probe transcripts in the dotprofile `sessions/ccprobe/` (RFI baf2-7) | "leave, gitignore it, add README.md and CLAUDE.md file that concicesly state each file there and how to use it on tests and which tests it was written for". Done: dotprofile 779de58 |
| GB-16 | Start baf2-7 now (RFI baf2-9) | "yes". Stale dotprofile `.git/index.lock` (RFI baf2-6): "yes", removed |
| GB-17 | Subagent model | "Use Opus 5.5 with medium effort for all subagents starting now.  you should be able to set model when launching.  ask subagents to do same recursively" (Task `model: claude-opus-5-5-medium`) |
| GB-18 | profile.json section for Grok Build settings (RFI baf2-12 / baf2-7-1) | "12) yes" (new top-level `grok.config` mirroring `~/.grok/config.toml`, with the live model value `claude-opus-5-5[fast=false,context=1m]`) |
| GB-19 | `~/.cursor/cli-config.json` writes (RFI baf2-13 / baf2-7-2) | "13) yes" (retire setup-user-cursor step 3; leave the user's file untouched) |
| GB-20 | Setup script's Cursor CLI install and `agent` symlink step (RFI baf2-14 / baf2-7-3) | "14) yes" (a follow-up PR, not baf2-7's) |
| GB-21 | Auto-compact threshold for custom-endpoint models (RFI baf2-10) | "i dont use custom endpoints, can set to whatever" (kept at 100) |
| GB-22 | baf2-8's one-comment `.cursorignore` edit with a Perl one-liner (RFI baf2-15) | "15) yes" |
| GB-23 | Spend 2-3M tokens to prove where a 1M-context hosted model compacts (RFI baf2-11) | "record the inferred result" (about 850k tokens, inferred from the fixed 85% measured on claude-haiku-5-5; confirm when a real session reaches it) |
| GB-24 | Subagent model after the Opus quota ran low (replaces GB-17 for new launches) | "we are almost out of opus tokens here on cursor.  from now on when you launch subagents use either grok 4.7 high thinking or composer 2.5 in highest thinking possible.  you decide which model to use, idk which one works better/is smarter." Session commander chose `grok-4.7-high` (no measured comparison; reasoning: general model for long rule-heavy briefs and orchestration) |

Earlier in the same session (verbatim): "we are going to expand our harness
artifacts with new knowledge we gather from docs and tests.  i want to focus
on skills, rules and hooks that help with delegation and other context
management features such as auto compaction." and "test/verify that they make
it to my cursor settings.json and that they work on a relaunch of cursor
agent binaries."

## Findings (session baf2, 2026-12-10)

Reports: `.aitools/channel/handoffs/2026-12-10_91343f5b-missions/<mission>/`
(baf2-4-settings-source, baf2-5-compaction-tests, baf2-6-hooks). Docs quotes
read before the 09:49 rewrite: `baf2-docs-before-0949.md` in the same
directory.

| # | Finding | Evidence | State |
|---|---------|----------|-------|
| F-1 | `Task` subagents nest 5 levels below the session; level 5 has no `Task` tool and `host.agent` fails with "child agents cannot start at Grok Build's subagent max depth" | probe baf2-1, five subagent transcripts under the session's `subagents/`; docs `26-config-reference.md` `subagents.max_depth` (default 5 daemon route, 1 shell route) | verified |
| F-2 | A subagent (via `Task` at levels 1 and 2, and via workflow `host.agent`) starts with the project `Claude.md`, every `.claude/rules/*.md` in full, `.mdc` rules in full or as a stub (stub when they have `globs`), the user CLAUDE.md, the user rules, the relay mirror (`~/.cursor/AGENTS.md`, 84 KB), memory, git status, tool catalog; about 85k tokens | probes baf2-2 (L1, L2) and baf2-3 (workflow), quotes checked against the session's own context | verified |
| F-3 | A subagent gets NO skills list and NO parent conversation; `@` references in CLAUDE.md are not resolved. The main session gets an `<available_skills>` block | same probes (canaries C9, C17, C22); baf2-4 (2730-3) | verified |
| F-4 | Grok Build ignores `paths:` frontmatter in `.claude/rules` (loads `hook-lifecycle.md`, `tool-evaluation.md`, `tool-lifecycle.md` always) but honours `.mdc` `globs` | probes + frontmatter read from disk; docs: a `*.md` rule loads whole whatever its frontmatter says | verified |
| F-5 | Five user rules load twice (from `~/.claude/rules/*.md` and the `~/.cursor/rules/*.mdc` fan-out), about 33 KB; `compat.cursor.rules = false` ends it | probes + `wc -c`; baf2-4 (2730-3) | verified |
| F-6 | A workflow `host.agent` agent can itself spawn (`Task` via `CallDynamicTool`, `host.agent` via `Execute`); call form `host.agent("<string>")`, then `await h.wait()`; options keys unknown, the Task tool sets `model` | probe baf2-3, `String(host.agent)` | verified |
| F-7 | Grok Build runs the hooks in `~/.claude/settings.json` (the folder must be trusted; aitools is). `Bash` matches Grok Build's Shell tool and `Write\|Edit` its Write tool; delegation-duty-guard does nothing on Grok Build's `Task` launches; SessionEnd hooks fire at every subagent's end; Stop hooks also fire at session end, where command-channel-stop can lose a directive. `~/.cursor/hooks.json` does not exist on this machine | baf2-6 (live blocks in this session; b2eb-1 isolated probes) | verified in part; baf2-6 report pending |
| F-8 | Documented context settings (`[session] auto_compact_threshold_percent`, per-model threshold and `context_window`, four `features.compaction_*` keys, `[compaction.pruning]`) | docs; see F-13 for what they do | superseded by F-13 |
| F-9 | `profile.json` deploys only `cursor.cli.vimMode` and `cursor.cli.model` to `~/.cursor/cli-config.json` (`setup-user-cursor`); live model drifted (profile `claude-opus-5-5`, file `claude-haiku-5-5`); nothing manages `~/.grok/config.toml` | `profile.json`, `cli-config.json`, `setup-user-cursor.sh` header | verified; see F-12 |
| F-10 | Rule and context sources and their switches (config key and `GROK_*_ENABLED=0/false` identical): `compat.cursor.rules` drops `~/.cursor/rules`, project `.cursor/rules` (every `.mdc` mode) and `.cursorrules`; `compat.claude.rules` drops `~/.claude/rules` and project `.claude/rules`; `compat.claude.agents` drops only `~/.claude/CLAUDE.md` and project `.claude/CLAUDE.md`; `compat.cursor.agents` drops only `~/.cursor/AGENTS.md` (the relay mirror); `compat.*.skills/.hooks/.mcps` drop that vendor's sources. Native (no switch): `~/.grok/rules/*.md`, `~/.grok/AGENTS.md`, project `.grok/rules/*.md` (needs trust), `[paths] extra_rule_dirs`, `AGENTS.md`/`Claude.md`/`CLAUDE.md` from repo root to cwd; all load whole. Only `.cursor/rules` `.mdc` can be glob-scoped (a stub). Home sources load only when the workspace is inside `$HOME`. An account-level rule ("General questions: answer first, then build") survives every switch; its source is undocumented | baf2-4 (2730-3), isolated `env -i` canary runs + `grok inspect --json` | verified |
| F-11 | Two docs sets overwrite `~/.grok/docs/user-guide/`: agent-host 2.0.15 writes its 29-file set on app commands (`inspect`, `about`; not on `--version`/`--help`); the legacy 0.2.51 and 0.2.3 binaries write a 22-file set even on `--version`. Mission runs with the real home flipped them at 09:49:40 and 09:52:23; the live set is the 2.0.15 one (sha256-verified). Legacy binaries moved (GB-8) | baf2-4 (2730-1) isolated reproduction | verified |
| F-12 | Grok Build reads `$GROK_HOME/config.toml` (`~/.grok/config.toml`), not `~/.cursor/cli-config.json` (model and deny rule there ignored; malformed copy no warning; nothing writes it since the 2026-12-10T01:26Z switch). cursor.com's configuration doc redirects to docs.grok.com/build/settings/reference (config.toml only). `~/.grok/bin/grok` -> `agent-host` 2.0.15; `~/.cursor/grok-switch.json` records the Cursor CLI channel switch | baf2-4 (2730-1, 2730-2) authenticated isolated turns | verified |
| F-13 | Compaction on the daemon route: hosted models (incl. `claude-opus-5-5`) ignore every threshold setting and compact at a fixed 85% at the start of the next turn; custom-endpoint models honour it (100 = at the full window, forced compaction on rejection). No setting disables auto-compaction. The four `features.compaction_*` keys and all `[compaction.pruning]` keys have no effect (nothing is pruned). Manual `/compact` (gemini-3.7-flash-low) kept 7/7 facts and the last user message verbatim; auto-compaction (session model) kept 5-6/7, nothing verbatim, and lost the last assistant reply. Sessions are `session.sqlite` under `agent-host/` | baf2-5 report and its four delegate reports | verified |
| F-14 | Relaunch: each `agent` window runs its own daemon (no shared service on this machine), so quitting every window and starting a new one reads `config.toml`, hooks, rules and skills fresh; `grok -p` always starts its own daemon. In leader mode the threshold keys, `context_window` and `subagents.max_depth` need a service restart. Safe relaunch procedure: baf2-4 `2730-4-reload-report.md` | baf2-4 (2730-4), baf2-5 (5929-4) | verified |
| F-15 | Test isolation: any `grok`/`agent` app command writes state into its home, and the live session exports about 25 `GROK_*`/`CURSOR_*` variables into child shells (one points into the live `~/.grok`). Isolated runs use `env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=...` plus a copied `auth.json` | baf2-4 (2730-2), baf2-5 | verified |

## Missions

Mission commanders orchestrate: they split their work into small batches and
delegate each to a fresh subagent (2-3 files or one test group per batch),
verifying between batches (GB-6). Every new subagent runs on
`grok-4.7-high` and passes that order down (GB-24, which replaces GB-17
for launches after 11:43). Briefs live in
the session scratch directory as `baf2_<mission>-brief.md`. Reports go to
`.aitools/channel/handoffs/2026-12-10_91343f5b-missions/<mission>/`.

| Mission | Phase | Objective | Depends on | Ships | State |
|---------|-------|-----------|------------|-------|-------|
| baf2-4-settings-source | 1 | Establish what `agent` and `grok` are, which config file Grok Build reads, which rule, skill and hook sources it loads | none | report | done (report v1.1) |
| baf2-5-compaction-tests | 1 | Test every compaction and pruning setting and recommend the max-fidelity block | none | report | done |
| baf2-6-hooks | 1 | Hooks under Grok Build's tool names; SubagentStart skills-list hook and the rule text (D-DEL15, GB-5); PreCompact/PostCompact hooks for `/handoff` (GB-3) | none | PR | PR #205 open, CI green (2026-12-10 13:15). Review is baf2-9. Do not merge |
| baf2-7-profile-deploy | 2 | Deploy the chosen settings from `profile.json` to `~/.grok/config.toml` (F-12), verified under an isolated `HOME`, then on a relaunch (F-14) | baf2-4, baf2-5 | PR | Tasks 1-2 committed on `feature/baf2-7-grok-config` (`b5982900`). Opus commander stopped. Resumed by baf2-10 from Task 3 |
| baf2-8-grok-build-docs | 2 | Record everything in tool-ops (key and reference renamed `grok-build`), the tool registry, the glossary, `/delegate`, `/handoff`, the `/tool-ops` skill, rule text, `.gitignore` (GB-9 to GB-14) | all reports | PR | 16 commits on `docs/baf2-8-grok-build-docs`, not pushed. Opus commander stopped. Resumed by baf2-11 |
| baf2-9-review-205 | 2 | Independent review of PR #205. The reviewer did not write that PR and does not get the author's working notes | baf2-6 | PR comment | launched |
| baf2-10-profile-resume | 2 | Finish baf2-7 from Task 3 (step 6, retire step 3) through its PR. Do not merge | baf2-7 Tasks 1-2 | PR | launched |
| baf2-11-docs-resume | 2 | Finish baf2-8, merge `origin/main`, push, open the PR. Do not merge. Leave the lines baf2-10 owns | baf2-8 commits | PR | launched |

## Safety constraints (every mission)

- Never stop or restart the Grok Build service: no `grok leader kill`, no
  killing `~/.grok/runtime` processes. The session commander runs inside it.
- Never edit `~/.grok/config.toml`, `~/.claude/settings.json`,
  `~/.cursor/cli-config.json` or any live file under `~/.grok`, `~/.claude`,
  `~/.cursor` in place. Test with an isolated home (F-15), a temp project,
  environment variables or command flags. If a test cannot run any other
  way, stop and report it as a blocker with the proposed edit.
- Any `grok` or `agent` command, `--help`, `--version` and `inspect`
  included, runs only under `env -i` with an isolated `HOME` and
  `GROK_HOME` (F-11, F-15).
- Never run `aitools`, `aitools install`, `setup-user-*`, `deploy-harness`
  or `scripts/build-deploy.sh` against the real `HOME`.
- Code changes: own worktree off `origin/main`, PR to `main`, CI green,
  independent review as a PR comment; never merge, tag or force-push.

## Open questions

- Long term (GB-7): the agent CLI gets native rules (F-10: `~/.grok/rules`,
  project `.grok/rules`, `extra_rule_dirs`, `AGENTS.md`) and stops depending
  on Claude Code rules; glob-scoped loading exists only in `.cursor/rules`
  `.mdc`. Needs its own plan or roadmap row.
