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

v1.1 (2026-12-10, session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2, sid4 `baf2`):
decisions GB-7, GB-8; findings F-10, F-11; RFI baf2-2 closed. v1.0 same day.

## Commander decisions (2026-12-10, verbatim answers to the scope form)

| ID | Question | Commander's answer (verbatim) |
|----|----------|-------------------------------|
| GB-1 | Which product to test and manage | "agent cli is now grok build.  they are synonymous.  the IDE is its own thing we are not touching that.  so grok build/agent cli only.  tool-ops / tool-registry and our governed vocabulary should document this" |
| GB-2 | Which settings file | "the settings file for grok build / agent-cli .  is cli-config.json still supported? it might be deprecated.  idk. or config.toml maybe is for the old grok? test/verify and check official docs" |
| GB-3 | Target context profile | "max fidelity and control.  thresholds at 100% if it disables auto compact.  test it.  for compaction we may want to use pre/post hooks for our /handoff skill (idk if we have it available for cursor.  we should)" |
| GB-4 | Managed-tool onboarding | "agent cli has been a managed tool and it has become grok build by name so its just part of our tool lifecycle management" |
| GB-5 | How delegates get the skills list | "hook that computes and gathers the skills list dynamically through iteration.  rule should mention hook and what it does and if nothing was injected ask agent to gather skills list into context by giving it path of harness and repo skills directories" |
| GB-6 | How to run the work | "run all of this as missions and have the mission commanders use subagent-driven execution.  since we dont have hooks for skills today the delegatino prompts must include explicit instructions of all skills." |

| GB-7 | Which rules source Grok Build should stop loading (the five user rules load twice, F-5) | "turn off cursor rules for now, long term i want to support agent cli with native cursor rules and not depend on claude code rules" |
| GB-8 | Legacy Grok binaries in `~/.grok/downloads` (RFI baf2-5) | "yes" (to: move them to a dated backup folder outside `~/.grok` once baf2-4 no longer needs them) |

Earlier in the same session (verbatim): "we are going to expand our harness
artifacts with new knowledge we gather from docs and tests.  i want to focus
on skills, rules and hooks that help with delegation and other context
management features such as auto compaction." and "test/verify that they make
it to my cursor settings.json and that they work on a relaunch of cursor
agent binaries."

## Findings so far (session baf2 probes, 2026-12-10)

| # | Finding | Evidence | State |
|---|---------|----------|-------|
| F-1 | `Task` subagents nest 5 levels below the session; level 5 has no `Task` tool and `host.agent` fails with "child agents cannot start at Grok Build's subagent max depth" | probe baf2-1, five subagent transcripts under the session's `subagents/`; docs `26-config-reference.md` `subagents.max_depth` (default 5 daemon route, 1 shell route) | verified |
| F-2 | A subagent (via `Task` at levels 1 and 2, and via workflow `host.agent`) starts with the project `Claude.md`, every `.claude/rules/*.md` in full, `.mdc` rules in full or as a stub (stub when they have `globs`), the user CLAUDE.md, the user rules, the relay mirror (`~/.cursor/AGENTS.md`, 84 KB), memory, git status, tool catalog; about 85k tokens | probes baf2-2 (L1, L2) and baf2-3 (workflow), quotes checked against the session's own context | verified |
| F-3 | A subagent gets NO skills list and NO parent conversation; `@` references in CLAUDE.md are not resolved | same probes (canaries C9, C17, C22) | verified |
| F-4 | Grok Build ignores `paths:` frontmatter in `.claude/rules` (loads `hook-lifecycle.md`, `tool-evaluation.md`, `tool-lifecycle.md` always) but honours `.mdc` `globs` | probes + frontmatter read from disk | verified |
| F-5 | Five user rules load twice (from `~/.claude/rules/*.md` and the `~/.cursor/rules/*.mdc` fan-out), about 33 KB | probes + `wc -c` | verified |
| F-6 | A workflow `host.agent` agent can itself spawn (`Task` via `CallDynamicTool`, `host.agent` via `Execute`); call form `host.agent("<string>")`, then `await h.wait()` | probe baf2-3, `String(host.agent)` | verified |
| F-7 | Grok Build loads hooks from `~/.claude/settings.json` and `~/.cursor/hooks.json` once the folder is trusted (aitools is trusted); the aitools hook matchers use Claude Code tool names (`Bash`, `Write\|Edit`, `Agent`, `Workflow`) while Grok Build's tools are `Shell`, `StrReplace`/`Write`, `Task` (through `CallDynamicTool`) | docs `10-hooks.md` "Hook Locations"; `~/.grok/trusted_folders.toml`; `~/.claude/settings.json` | docs only; firing not tested |
| F-8 | Context settings documented in `~/.grok/config.toml`: `[session] auto_compact_threshold_percent` (default 85), per-model `auto_compact_threshold_percent` and `context_window`, `features.compaction_mode` (summary/transcript/segments), `features.compaction_detail`, `features.compaction_verbatim_input` (default true), `features.two_pass_compaction` (default true), `[compaction.pruning]` (on by default: soft-trim over 4000 chars to 1500+1500, placeholder after 10 turns); hooks `PreCompact`/`PostCompact` (matcher `manual`/`auto`; their `systemMessage` is dropped) | docs `26-config-reference.md`, `13-memory.md`, `04-slash-commands.md`, `10-hooks.md`; remote overrides all null in `agent-host/daemon-*.remote-settings.json` | docs only; untested |
| F-9 | `profile.json` deploys only `cursor.cli.vimMode` and `cursor.cli.model` to `~/.cursor/cli-config.json` (`setup-user-cursor`); live model drifted (profile `claude-opus-5-5`, file `claude-haiku-5-5`); nothing manages `~/.grok/config.toml` | `profile.json`, `cli-config.json`, `setup-user-cursor.sh` header | verified |
| F-10 | Grok Build rule sources (docs `12-project-rules.md`, 29-file set): `compat.claude.rules` switches off `~/.claude/rules` AND every project `.claude/rules`; `compat.cursor.rules` switches off `~/.cursor/rules`, project `.cursor/rules` and `.cursorrules`; `compat.claude.agents` (CLAUDE.md files) is separate; `$GROK_HOME/rules`, project `.grok/rules` and `[paths] extra_rule_dirs` always load; a `*.md` rule loads whole whatever its frontmatter says (explains F-4); an `.mdc` loads whole with `alwaysApply: true`, as a pointer with `globs` | docs, 2026-12-10 | docs only; isolated test assigned to baf2-4 |
| F-11 | Two docs sets overwrite `~/.grok/docs/user-guide/` depending on which binary ran last: agent-host 2.0.15 (`grok`, installed) writes 29 files; the legacy `~/.grok/downloads/grok-0.2.51-macos-aarch64` and `grok-macos-aarch64` (0.2.3) write 22, even for `--version`. Mission runs with the real home flipped them at 09:49:40 and 09:52:23; the live set is the 2.0.15 one (sha256-verified by baf2-4). Any `grok`/`agent` call, `--help`/`--version`/`inspect` included, writes state: tests set an isolated `GROK_HOME` and `HOME` | baf2-4, baf2-6 reports; `ls -la` | verified (legacy-binary cause under isolated confirmation) |

## Missions

Mission commanders orchestrate: they split their work into small batches and
delegate each to a fresh subagent (2-3 files or one test group per batch),
verifying between batches (GB-6). Briefs live in the session scratch
directory as `baf2_<mission>-brief.md`. Reports go to
`.aitools/channel/handoffs/2026-12-10_91343f5b-missions/<mission>/`.

| Mission | Phase | Objective | Depends on | Ships |
|---------|-------|-----------|------------|-------|
| baf2-4-settings-source | 1 | Establish what `agent` and `grok` are on this machine, which config file(s) Grok Build reads (`config.toml`, `cli-config.json`), and which rule, skill and hook sources it loads; official docs + tests | none | report |
| baf2-5-compaction-tests | 1 | Test every compaction and pruning setting in F-8, including whether a 100% threshold disables auto-compaction, and recommend the max-fidelity block with evidence | none | report |
| baf2-6-hooks | 1 | Make the aitools hooks match Grok Build's tool names; build the SubagentStart skills-list hook and the rule text (GB-5); build PreCompact/PostCompact hooks for `/handoff` (GB-3) | none | PR |
| baf2-7-profile-deploy | 2 | Deploy the chosen settings from `profile.json` to the file Grok Build reads, verified under an isolated `HOME`, then on a relaunch | baf2-4, baf2-5 | PR |
| baf2-8-governance-docs | 2 | Record everything in tool-ops, tool-registry (agent CLI = Grok Build, GB-1, GB-4), the glossary, `/delegate` "Environment limits", `/handoff` | all | PR |

## Safety constraints (every mission)

- Never stop or restart the Grok Build service: no `grok leader kill`, no
  killing `~/.grok/runtime` processes. The session commander runs inside it.
- Never edit `~/.grok/config.toml`, `~/.claude/settings.json`,
  `~/.cursor/cli-config.json` or any live file under `~/.grok`, `~/.claude`,
  `~/.cursor` in place. Test with an isolated `GROK_HOME`/`HOME`, a temp
  project, environment variables or command flags. If a test cannot run any
  other way, stop and report it as a blocker with the proposed edit.
- Never run `aitools`, `aitools install`, `setup-user-*`, `deploy-harness`
  or `scripts/build-deploy.sh` against the real `HOME`.
- Code changes: own worktree off `origin/main`, PR to `main`, CI green,
  independent review as a PR comment; never merge, tag or force-push.

## Open questions

- RFI baf2-1 (record Grok Build's subagent depth in tool-ops): folded into
  baf2-8.
- RFI baf2-2 (rules loaded twice): closed by GB-7. baf2-7 deploys
  `compat.cursor.rules = false` to Grok Build's config from `profile.json`.
  Long term (GB-7): the agent CLI gets native Cursor rules (generated `.mdc`
  or `.grok/rules`) and stops depending on Claude Code rules; needs its own
  plan or roadmap row once baf2-4 reports which rule sources work.
