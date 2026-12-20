# Handoff reference

**Intent**: **Purpose**: Hold the `/handoff` material that is not needed to write a handoff: version history, doctrine notes, harness support, tests run, delegate lookup, quality criteria, and the accepting-agent walkthrough after `/compact`. **Scope**: Reference detail moved out of `shared/skills/handoff/SKILL.md`. NOT the writing process (`shared/skills/handoff/SKILL.md`). NOT per-harness ops catalogs (`reference/tool-ops-claude-code.md`, `reference/tool-ops-grok-build.md`, `reference/tool-ops-antigravity.md`). **Audience**: An accepting agent after `/compact`, and any agent checking harness support, tests, quality criteria, or transcript-reading steps for a handoff.

v1.1 (2026-12-19). Split from `/handoff` v2.6. A version, not a draft (D-DEL5). Adversarial-review cuts: one quality-criteria taxonomy, less restated harness text, unique headings kept.

## Version history

Moved from `shared/skills/handoff/SKILL.md`. Later skill versions record the split; this log keeps the earlier text.

- **v2.0**, 2026-11-15 (commander, session a9074793-c: "change handoff skill so that the handoff happens at the terminal just like we did in this round and is not delegated"). v1.x was an 8-step workflow in which S2, S3 and Verifier subagents audited the session and wrote and verified a handoff file; v2.0 retires it (its text is in the skill file's git history).
- **v2.1**, 2026-11-15 (commander: "unless otherwise asked to do so, handoff skill should not produce any delegates or artifacts"): no artifacts either (no file, scratch file or commit) unless he asks; a delegate only when he asks.
- **v2.2**, 2026-12-10 (mission baf2-11-1-handoff): "Harness support" gains a Grok Build row. Measurements: "Harness support" and `reference/tool-ops-grok-build.md`.
- **v2.3**, 2026-12-10 (remediation 1d6c-17-fix-pr210): "After `/compact`" notes the Grok Build JSONL reader gap. Detail: "After compact on Grok Build".
- **v2.4**, 2026-12-11 (mission 1d6c-27-w2-2a-lifecycle-skills): "Harness support" gains an Antigravity row; Step 2 adds Antigravity delegate tracking; "After `/compact`" adds an Antigravity paragraph.
- **v2.5**, 2026-12-11 (mission 9e9b-3-toolops-agy): marks PR #205 compaction-handoff merged and updates `scratch-init` to `shared/hooks/ait_hooks/hooks/session_start_init.py`.
- **v2.6**, 2026-12-19 (user session in Cursor IDE): markdown lint fixes, refactoring of reference material, condensation for token efficiency.
- **v2.7**, 2026-12-19: writing process stays in the skill; this reference holds harness support, tests, doctrine notes, delegate lookup, and the after-`/compact` walkthrough.
- **v2.8**, 2026-12-19: skill description is trigger-only; handoff sections reordered for the reader; executive summary required; short example, excuse counters, and eval prompts added.
- **v2.9**, 2026-12-19: `/scratch` alignment: name the session scratch directory, never store a handoff in scratch, write a requested file to a tracked path; red flags; hook-named after-`/compact` pointer.
- **v2.10**, 2026-12-19: handoff quality criteria moved from the skill to this reference.
- **v2.11**, 2026-12-19: skill description expanded; skill wording compressed; duplicate harness headings renamed so MD024 does not fire.
- **v2.12**, 2026-12-19: adversarial-review cuts; quality-criteria table aligned to the skill's nine checks.

## Doctrine

The skill uses these as thinking tools, not formal frameworks. Glossary English terms are the governed names; the German names are provenance (commander, 2026-11-12).

- **Main effort** (Schwerpunkt): every handoff declares a single decisive objective for the accepting session. There is exactly one. Work that does not serve it is deferred or excluded.
- **Situation assessment** (Lagebeurteilung): structured assessment of session state before writing the handoff. Walks Forces, Terrain, Logistics, Assumptions, and Friction rather than a free-form summary. The same categories apply at other transition points (session start, delegation, batch boundary, incident response).
- **Friction** (Reibung): explicit inventory of what makes the handoff difficult: large scratch directories, decisions that exist only in conversation, dependency chains, context constraints. Friction is planned for, not ignored.
- **Thinking along** (Mitdenken): write for the accepting agent's intent, not only the mechanical steps. Determine the session objectives and give the receiving agent the references and provenance it needs.

## Harness support

| Harness | Status |
| --- | --- |
| Claude Code | Tested: Claude Code 2.1.325, CLI, macOS, 2026-11-15. Result: Tests run row 1. Detail: `reference/tool-ops-claude-code.md` item #36 |
| Grok Build (the agent CLI; also called the Cursor CLI; `grok` and `agent`) | Compaction measured 2026-12-10, macOS, `grok` 2.0.15, on `claude-haiku-5-5`. The `/handoff` procedure is not tested end to end in Grok Build. Detail: `reference/tool-ops-grok-build.md` "Compaction and pruning". A hosted model (served through the hosted backend, not a custom-endpoint model whose entry has `base_url`) ignores every threshold setting, including `[session] auto_compact_threshold_percent`, `[model.<id>] auto_compact_threshold_percent` and `GROK_AUTO_COMPACT_THRESHOLD_PERCENT`, and compacts at a fixed 85% of the context window at the start of the next turn. No setting disables auto-compaction. The same fixed 85% for `claude-opus-5-5` is inferred from that hosted-model path (F-13). A 1M-context hosted model is expected to compact at about 850,000 tokens, inferred from that 85%, not measured; confirm when a real session reaches it (GB-23). Manual `/compact` kept the last user message verbatim. Auto-compaction kept nothing verbatim and lost the last assistant reply. Do not edit the live `~/.grok/config.toml`, and do not claim a threshold setting stops or delays compaction on a hosted model. A custom-endpoint model (`base_url`) honours its threshold and still cannot disable compaction; this reference does not edit the live file for that either. Compaction-handoff hooks (merged in [PR #205](https://github.com/nobul-tech/aitools/pull/205)) now run via `shared/hooks/dispatch.py` (`compaction_handoff.py`; see "Hooks in Grok Build"). Not verified on Windows or Linux. |
| Antigravity (Antigravity 2.0, `agy`) | Not yet tested; follow the untested-harness protocol below. Antigravity has no `SessionEnd` hook and does not auto-load `~/.claude/` rules or skills across compaction. Detail: `reference/tool-ops-antigravity.md` "Known Gaps and Untested Areas". |
| Other harnesses aitools supports (Cursor IDE, Cursor cloud agents) | Not yet tested; follow the untested-harness protocol below. Grok Build, the agent CLI also called the Cursor CLI, is the row above. |

Claude Code on Windows and Claude Code web run the same harness but were not part of the test.

### Untested-harness protocol

On an untested harness or environment, tell the commander before he compacts that this is untested there. After the compaction, the accepting agent checks the handoff against the session transcript (where the harness keeps one) or asks the commander to paste it back. Report the result as a session RFI so this table and the harness's ops reference can be updated. Grok Build is not that untested case for compaction: the Grok Build row states what was measured and that the handoff procedure is not tested end to end.

## Tests run

| Date | Harness | What was tested | Result | Source |
| --- | --- | --- | --- | --- |
| 2026-11-15 | Claude Code 2.1.325, CLI, macOS, session a9074793-c | Terminal handoff printed as the last reply, then `/compact` | Resumed session found the handoff word for word after the compaction summary and confirmed it against the session transcript | `reference/tool-ops-claude-code.md` item #36 |
| 2026-12-10 | Grok Build `grok` 2.0.15, macOS, `claude-haiku-5-5` | Compaction behavior | Hosted model compacts at a fixed 85%; manual `/compact` kept the last user message verbatim; auto-compaction kept nothing verbatim and lost the last assistant reply. `/handoff` procedure not tested end to end | `reference/tool-ops-grok-build.md` "Compaction and pruning" |
| 2026-12-10 | Grok Build JSONL | `read-session.py` / `read-session-full.py` | Return no exchanges: JSONL has no top-level `"type"` key | `/handoff` v2.3; `reference/tool-ops-grok-build.md` "Sessions and transcripts" |
| — | Antigravity `/compact` | Whether the last reply is kept word for word | Unknown; untested | `reference/tool-ops-antigravity.md` "Known Gaps and Untested Areas" |
| — | Claude Code on Windows; Claude Code web; Cursor IDE; Cursor cloud agents | `/handoff` after compaction | Not part of the Claude Code macOS test; untested | this file, "Harness support" |

## Finding running delegates

Use this when writing Step 2 of the skill. Also read the tool-ops file for the harness in use.

### Finding delegates on Claude Code

Find the `.meta.json` under the session's `subagents/` directory whose `description` starts with the mission name. Detail: `reference/tool-ops-claude-code.md`.

### Finding delegates on Grok Build

Use the parent/child transcript paths and launch ids in `reference/tool-ops-grok-build.md` "Sessions and transcripts" and "Subagents". Reader warning: "After compact on Grok Build".

### Finding delegates on Antigravity

The subagent's `conversationId` and `Role` identify it. List running subagents with `manage_subagents` (`Action: "list"`) and reach them with `send_message`. Detail: `reference/tool-ops-antigravity.md` "Delegation and Subagent Behavior".

## After `/compact`: the accepting agent

The `/handoff` skill is the writing process. An accepting session after `/compact` follows this section.

### Common steps

1. Find the handoff with the harness method below.
2. Check it is complete when an action depends on its exact words: search the session transcript for a phrase unique to the handoff and compare. Read the search output in the tool result; save it to a file only if the commander asks.
3. Treat the summary as compressed: re-read from the transcript anything an action depends on word for word.
4. Re-check the staleness items (missions may have reported, branches may have moved), then act on the main effort.

### After compact on Claude Code

1. Find the handoff: the reply kept word for word after the compaction summary.
2. Search with `python3 ~/.aitools/bin/read-session.py <transcript> --search "<phrase>"`. The Claude Code summary names the transcript path.
3. The Claude Code summary says it was written without seeing the kept messages, so where the two disagree on what has happened, the kept messages are newer.

Detail: `reference/tool-ops-claude-code.md` item #36 and "Compaction and the Terminal Handoff (#36)".

### After compact on Grok Build

Step 1 is not the Claude Code result. Compaction measurements: "Harness support" Grok Build row.

Check the handoff against the transcript that "Sessions and transcripts" in `reference/tool-ops-grok-build.md` names: the session JSONL under `$AGENT_TRANSCRIPTS` using the root-session form. Grok Build JSONL uses `{"role":"user"|"assistant","message":{"content":[...]}}` with no top-level `"type"` key, so `read-session.py` and `read-session-full.py` currently return no exchanges on Grok Build transcripts (verified 2026-12-10). Until a Grok Build reader ships, search the JSONL with `jq` or a short Python/Perl script (never loading it whole). That section names no reader for `session.sqlite`. Do not invent one.

Compaction-handoff hooks (merged in [PR #205](https://github.com/nobul-tech/aitools/pull/205)) now run via `shared/hooks/dispatch.py` (`compaction_handoff.py`; see "Hooks in Grok Build").

Why a threshold never reaches a hosted model: `reference/tool-ops-grok-build.md` "Relaunch and when settings apply".

### After compact on Antigravity

`/compact` is untested (see "Harness support"). After compaction:

1. Re-read your required Option (b) rules, `CLAUDE.md` files, and active skills in full with `read_file` (continuing with `ByteOffset` / `StartLine` on any `Partial read`), because Antigravity does not auto-load `~/.claude/` files across compaction (`reference/tool-ops-antigravity.md` "Loading the Harness").
2. Verify the handoff against the session transcript at `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (and specific lines of `transcript_full.jsonl` when `truncated_fields` is present). `read-session.py` and `read-session-full.py` do not parse Antigravity JSONL. Search with `jq` instead, never loading the transcript whole. Filter for `USER_INPUT` steps or a phrase unique to the handoff.
3. Report whether `/compact` preserved the handoff verbatim as a session RFI so the "Harness support" table and `reference/tool-ops-antigravity.md` can be updated.

## Situation assessment at other transition points

The situation-assessment categories (Forces, Terrain, Logistics, Assumptions) are not specific to handoffs. They apply at any transition point where context may be lost or assumptions may fail.

### Where walkthroughs are needed

| Transition point | Why | Key categories |
| --- | --- | --- |
| **Session end** (handoff) | Full context transfer | All five |
| **Session start** | Assess inherited state, detect drift | Forces (what exists), Terrain (what changed), Assumptions (what prior session assumed) |
| **Delegation** (subagent launch) | Subagent lacks parent context | Terrain (context gap), Logistics (what files exist), Assumptions (Write access, scratch persistence) |
| **Batch boundary** (plan execution) | Fresh subagent per batch | Forces (what prior batches produced), Time (remaining work), Assumptions (prior batch correctness) |
| **Incident response** | Rapid situation assessment | Forces (what is broken), Time (urgency), Logistics (what tools/access available) |

### Walkthrough protocol

At each transition point, the agent walks through the applicable categories and asks "what are you assuming?" for each. The assumption flush is the most valuable step: 8 of 8 false assumptions in the exit-code-1 investigation would have been caught by an explicit walkthrough.

Each assumption gets tracked with:

- What is assumed
- Who assumed it (agent identity)
- When (session timestamp)
- Status: unverified (default) / verified (confirmed) / falsified (contradicted)
- Impact if falsified

## Handoff quality criteria

Longer definitions of the nine Step 4 checks in `shared/skills/handoff/SKILL.md`. A good handoff satisfies all of these:

| Criterion | What it means |
| --- | --- |
| **Self-containment** | First actions work from the handoff alone. Essential content is inline; depth is by reference. |
| **Reference integrity** | Every path exists and reaches the reader (same machine, or tracked). A `.scratch/` path reaches only this machine. |
| **Reading order** | Executive summary, provenance, main effort, then dependents; no cycles. |
| **Scope** | One main effort; specific exclusions with reasons; a clear line between do-now and defer. |
| **Completeness** | Every decision, open thread, running delegate, work product, and needed scratch file appears. |
| **Consistency** | No contradictions; section labels do not collide with decision ids; does not contradict prior handoffs. |
| **Harness correctness** | No missing harness feature is assumed; delegate reach matches this harness; compaction behaviour is stated for the harness in use, tested there or flagged as untested. |
| **Ambiguity** | No undefined terms, vague instructions, or two-meaning words. |
| **Barrier test** | Walk the accepting agent's first actions; the writer reviewed the draft; Provenance says it was not independently verified unless it was. |

## Cross-references

Repo-relative paths, with what each file is for:

- `shared/skills/handoff/SKILL.md` — writing process for a handoff or checkpoint
- `shared/skills/handoff/evals/evals.json` — `/handoff` eval prompts
- `reference/handoff-reference.md` — this file: harness support, tests, quality criteria, accepting-agent walkthrough
- `reference/tool-ops-claude-code.md` — Claude Code compaction, transcripts, item #36
- `reference/tool-ops-grok-build.md` — Grok Build compaction, transcripts, hooks
- `reference/tool-ops-antigravity.md` — Antigravity loading, delegation, transcripts, untested `/compact`
- `reference/delegation-reference.md` — delegation artifacts; handoff is not delegated unless asked
- `shared/rules/prompt-turn.md` — re-read, draft, review, deliver
- `shared/rules/delegation.md` — a handoff uses no delegate unless the commander asks
- `shared/skills/delegate/SKILL.md` — reading the commander's sessions; delegation duty
- `shared/skills/scratch/SKILL.md` — scratch files
- `.claude/skills/glossary/SKILL.md` — governed terms: handoff, accepting session, main effort, situation assessment, friction, thinking along
- `shared/hooks/dispatch.py` — hook dispatcher
- `shared/hooks/ait_hooks/hooks/compaction_handoff.py` — compaction-handoff hook
- `shared/hooks/ait_hooks/hooks/session_start_init.py` — session start init
- `scripts/read-session.py` — Claude Code transcript reader; deployed as `~/.aitools/bin/read-session.py`
