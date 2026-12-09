# aitools 2.0 principle candidates

Seed material for `guiding-principles.md`: the 86 detailed candidates from
the superpowers-vs-aitools study, each with the missions behind it. The
guiding principles themselves are the short list in `guiding-principles.md`
v2.0; this file is the place to mine detail and evidence.

**Intent**: **Purpose**: State what aitools 2.0 is and the principles every
2.0 design, plan, artifact and review follows, seeded with what the
superpowers-vs-aitools study learned and with aitools' own earlier
principles. **Scope**: The 2.0 definition, how the principles are written
and kept in force, the principles grouped by the three pillars and the six
context boundaries, the open decisions, and the ledger of earlier principles.
The evidence lives in the study report (`superpowers-study.html` beside this
file); the 2.0 architecture spec and the roadmap follow from this document.
**Audience**: The commander; every agent that designs, plans, writes or
reviews aitools 2.0 work; future users and contributors.

v1.0 (2026-12-09), session bdf7d5c4 (Session Commander 592a), written from
workflows 592a-W1, W2 and W3a. Status: proposed; the commander ratifies
principles by version.

## 1. What aitools 2.0 is

aitools 2.0 is three things for a user and every agent harness they work
with (Claude Code, Cursor, and new harnesses as they arrive):

1. **A context management system.** A collection of artifacts (rules,
   skills, hooks, references, registries) that gives each agent the right
   context at the right time, across every boundary context crosses:
   - within a session, turn to turn;
   - across compaction;
   - from agent to agent, as work is delegated down to sub-agents;
   - across sessions;
   - across repos;
   - holistically for the user, on every machine and environment they
     work in.
2. **A tool lifecycle management system.** It evaluates, installs,
   configures, updates and retires the AI tools agents depend on (agent CLIs
   and IDEs, MCP servers, CLI tools), with the same governance on every
   supported OS.
3. **A provisioning and sync automation system.** It delivers the artifacts
   and the tools to every machine, OS and environment the user works in, and
   keeps them aligned automatically.

aitools 2.0 serves individual users, is built for other users to adopt, and
is self-contained. Team-wide context management is the aitools 3.0 horizon.

Sources: the commander's definition (2026-12-09, session bdf7d5c4), in the
session commander's wording v1.2; the commander's answers of 2026-12-08
("Product for others first"; "Learn only, no dependency"); `reference/aitools.md`,
`CLAUDE.md`, the mission command RFCs and RFC 0011 v2.0, which the commander
named as the vision's sources.

Terms: a **harness** is an agent runtime (Claude Code, Cursor, Codex and the
like). **aitools** is the product above. Mission-command terms (commander,
brief, AAR, RFI) name roles and documents; in shipped artifacts the human is
named by role, and each user's profile supplies the person.

## 2. How these principles work

- **Positive statements.** Every principle says what to do and what is. A
  correction becomes the corrected fact, written as what is; the history of
  the correction stays in the conversation and the decision record. (The
  commander's order of 2026-12-09, and the lesson behind it, in section 3.)
- **Grouped, unranked.** The principles are grouped by pillar and by context
  boundary; their order is a grouping, and every principle carries equal
  weight (commander, 2026-12-09: "lets skip the ranking of principles").
- **Place in the instruction order.** The user's own words, newest first,
  rank above this document. A principle the commander has ratified records
  his words; an unratified principle is a harness artifact until he ratifies
  it (D-DEL6).
- **Each principle names its evidence.** The tag after each principle names
  the study missions behind it (`592a-<n>`); the report holds the claims,
  their verification and the sources.
- **Kept in force by checks.** Every plan and pull request for 2.0 states
  which principles it touches and how it meets them; an exception carries a
  written reason. A principle a machine can check becomes a check (P-11).
- **Amended by version.** Each change is a new version with its date, its
  reason and the principles it adds, changes or retires; the ledger in
  section 13 keeps earlier principles and what replaced them.
- **Open decisions are marked.** A principle that awaits the commander's
  ruling carries **[decision open]** and is listed in section 12; until he
  rules, the current rule stands.
- **Quotes stay verbatim.** Text that records the commander's words is quoted
  as he wrote it; the positive form applies to new and agent-written text.

## 3. The positive-statement principle, and why it exists

**Write every artifact as a positive statement of what is and what to do.**
After a correction, write the corrected fact as what is, and keep the record
of the correction in the conversation and the decision log.

Why. On 2026-12-09 the commander corrected the 2.0 definition, and the
session commander's next version opened with the negation of the old error
("aitools is not an agent harness"). The commander named the pattern: after a
correction, agents write down the negation of the correction. The cause the
agent gave: it wrote the correction for the person who corrected it, as proof
it had heard, and to fence the old error off. The reader of the artifact
meets the wrong idea for the first time in that negation, so the negation is
what teaches it to them. "Not X but Y" is also a strong default pattern in agent writing.

superpowers measured the cost of this form. Its writing-skills guidance
("Match the Form to the Failure") found that for shaping problems a
prohibition kept the unwanted content in play and produced more of it than a
positive recipe; it keeps prohibitions with rationalization tables for
discipline failures, where an agent knows the rule and breaks it under
pressure. aitools 2.0 follows both halves: positive statements by default,
and a firm rule with its reason where a discipline failure is measured.
Evidence: 592a-6, 592a-11, 592a-12; the commander's order of 2026-12-09.

## 4. Foundations: identity, audience, tiers

- **P-01.** Use the definition in section 1 as the one statement of what
  aitools is, in the README, the repository description and every
  orientation file. (592a-9, 592a-13)
- **P-02.** Give every artifact one declared tier (core, harness adapter,
  aitools project, opt-in package, personal overlay), place it in that tier's
  location, admit it to the core when it helps a different user on a
  different repo in a different harness, and run the same authoring checks,
  an audience-against-content check included, on every tier. (592a-6)
- **P-03.** Refer to the person an agent serves by role, resolve the role to
  the current user from their profile at run time, and read every identity a
  shared check or artifact needs from configuration. **[decision open]**
  (592a-6, 592a-9, 592a-2, 592a-37)
- **P-04.** Write each specific behaviour in a shared artifact as a stated
  default, and read the user's or project's choice from an override layer
  that updates leave intact and that extends the neutral template.
  **[decision open]** (592a-6, 592a-16)
- **P-05.** Make the first run succeed end to end for a new user on a fresh
  machine with the neutral template, on every supported harness and
  platform, and track time to first value as a primary product measure.
  (592a-35)
- **P-06.** Rank instruction sources once, explicitly, with the user's own
  words, newest first, above every artifact. (592a-8, 592a-39; D-DEL6)
- **P-07.** Check every 2.0 plan and pull request against these principles,
  justify each exception in writing, and amend the principles by dated,
  ratified versions. (592a-16, 592a-15)
- **P-08.** Carry aitools' own earlier principles forward through the ledger
  in section 13, each marked kept, revised or superseded with its evidence.
  (592a-41)
- **P-09.** Publish a contribution policy written for agents and people that
  states what a change carries to be accepted, its evidence and its
  authoring disclosure included. (592a-9)
- **P-10.** Review a fixed set of project-health numbers at every release
  (people with merge rights, open-item age, release lag, outside
  contributions) and act when one degrades. (592a-9)

## 5. Evidence and enforcement

- **P-11.** Turn every rule a machine can check into a check that gates the
  shared pipeline on every supported platform, lint prose artifacts against
  every known harness limit, and give each remaining prose rule an owner and
  a path to a check or an eval. (592a-1, 592a-2, 592a-40)
- **P-12.** Prove every check and monitor can fire with a planted known-bad
  case, and repair or retire a check that stays silent or always fires.
  (592a-2, 592a-12)
- **P-13.** Give every test a runner and a schedule in the shared pipeline on
  the platforms it targets, and cover each script's pre-existing-state and
  destructive paths. (592a-2, 592a-10)
- **P-14.** Use maintained standard linters (ShellCheck, PSScriptAnalyzer)
  for generic code checks once they pass /tool-eval, and keep bespoke checks
  for aitools-specific rules. (592a-2, 592a-10)
- **P-15.** Treat every behaviour-shaping artifact (rule, skill, hook
  message, CLAUDE.md line) as code: back each change with before-and-after
  evidence of its effect on agent behaviour, sized to the change's risk, and
  attach the evidence to the change. **[decision open]** (592a-12, 592a-2)
- **P-16.** Measure a behaviour change as a difference against a frozen
  control, with the decision rule fixed in advance, each probe proven able to
  fail on the control, every instrument pinned, deterministic checks wherever
  behaviour is observable, the expected answers kept out of the agent's
  reach, and each result reported as pass, fail or indeterminate. (592a-12)
- **P-17.** Run live-agent tests and evals in a sandbox (container or VM)
  with its own home directory and dedicated, capped credentials, verify the
  isolation inside the test, scrub transcripts, and commit sanitized verdicts
  with their provenance. (592a-12, 592a-36)
- **P-18.** Close a behavioural incident when a scenario that reproduces it
  fails before the fix and passes after it. (592a-12)
- **P-19.** Write every instruction as a positive statement, match its form
  to the failure it fixes, compare the wording against a control arm that
  carries the plain task, and ship the shorter of two equally effective
  phrasings. (Section 3; 592a-11, 592a-12)
- **P-20.** Lead every skill description with when to use it, and change the
  description convention after a measured triggering test on aitools' own
  skills. (592a-6, 592a-11)

## 6. Artifact organization

- **P-21.** Keep the product repository to shipped content, the code that
  ships and tests it, and current designs, and keep carry-forward state,
  session output and archives in a private git-tracked store.
  **[decision open]** (592a-1, 592a-7, 592a-37)
- **P-22.** Give every artifact and document one source file, versioned in
  place and through git history and tags, listed in one generated index with
  a true status, and describe the repository layout once, in one map.
  (592a-1, 592a-3)
- **P-23.** State each practice, rule and fact in exactly one artifact, point
  to it from everywhere else, mark superseded statements where they stand,
  and run a check that finds stale restatements and deployed copies that
  differ from source. **[decision open]** (592a-1, 592a-8)
- **P-24.** Package each skill as a self-contained directory of run-time
  material (SKILL.md plus the references, prompts, scripts and templates it
  uses), addressed by relative path with scripts called through their
  interpreter, and keep tests, scenarios, logs and backups in locations
  outside every deployed directory. (592a-1, 592a-11)
- **P-25.** Catalog every artifact kind in one manifest with one retirement
  mechanism that removes every deployed copy, and add a new artifact kind
  when a need exceeds every existing kind. (592a-1, 592a-42)
- **P-26.** Retire superseded knowledge, executed plans and legacy trees by
  deleting them from the live tree after their decisions move to a durable
  decision record, with a pointer to the replacement; git history is the
  archive, and each batch of deletions goes to the commander for one
  confirmation. **[decision open]** (592a-1, 592a-7, 592a-13)
- **P-27.** Incubate experiments in a separate opt-in lab tier and promote
  them into the core on measured evidence. (592a-1, 592a-6)
- **P-28.** Conform each artifact to the open cross-harness standard for its
  kind (Agent Skills, AGENTS.md), validate conformance in CI, and document a
  fallback or a stated availability for each harness-proprietary artifact.
  (592a-16, 592a-34)

## 7. Pillar 1, context boundary 1: within a session

- **P-29.** Keep the always-loaded kernel to identity, standing orders and
  triggers; load process with its skill, detail with its reference and
  reminders with the hook event that needs them; and have every artifact
  declare when it loads, what it costs and exactly what it governs.
  **[decision open]** (592a-11, 592a-40, 592a-43)
- **P-30.** Measure the whole always-loaded set on every change and report
  its growth to the user, judged by answer quality, compaction survival and
  the user's time. **[decision open]** (592a-11, 592a-40)
- **P-31.** Inject per-turn text as a short tripwire, and keep the early
  context prefix stable from turn to turn so prompt caching holds.
  **[decision open]** (592a-11)
- **P-32.** Give agents helper commands with flags and documented exit codes
  for every multi-step shell operation. (592a-14, 592a-39)
- **P-33.** Speak to the user in the user's own terms, and put the process
  trail where the user has chosen to read it. **[decision open]** (592a-14,
  592a-43)

## 8. Pillar 1, context boundary 2: across compaction

- **P-34.** Fit every artifact the harness loads or re-attaches within the
  harness's verified limit (Claude Code: 5,000 tokens per re-attached skill
  within 25,000 in total, observed as a 20,000-character cut), place
  safety-critical rules in its opening, keep situational detail in
  references read at the step that needs them, and enforce each limit in CI.
  (592a-1, 592a-11, 592a-34)
- **P-35.** Keep each mission's execution state in a durable ledger tied to
  its plan, and resume from the ledger and version control after any
  compaction, crash or restart. (592a-8, 592a-14)

## 9. Pillar 1, context boundary 3: agent to agent

- **P-36.** Give each delegate one task and a curated brief of exactly what
  that task needs, delivered as files with each exact value in one place,
  and take back a short status with a pointer to the full report on disk.
  **[decision open]** (592a-8, 592a-11, 592a-43)
- **P-37.** Scale the delegation protocol to the size and risk of the task.
  **[decision open]** (592a-8)
- **P-38.** Send each delegate its intent and objectives verbatim with their
  sources and the conflict-priority order, have it report blockers at once
  and denied writes as WRITE_BLOCKED, and take back an after action review
  measured against those objectives. (592a-8; D-DEL6, D-DEL8, D-DEL9, D-DEL11)
- **P-39.** Implement the mechanical steps of delegation (briefs, diff
  packages, workspaces, ledgers, report validation) as tested scripts, and
  keep judgment in prose and in the most capable seat. (592a-8)
- **P-40.** Have the delegating agent verify each delegate's claims against
  the artifacts on disk and dispatch a fresh, neutrally briefed reviewer that
  receives a prepared package, treats the author's report as claims to
  check, and returns a fixed-format verdict with graded severity.
  **[decision open]** (592a-8, 592a-14)
- **P-41.** Name the model of every dispatch deliberately for its role, and
  change a judgment role's model tier on outcome evidence.
  **[decision open]** (592a-8, 592a-43)
- **P-86.** Run delegation as mission command: the delegating agent states
  intent and objectives, the delegate acts on disciplined initiative within
  that intent and reports every deviation, and intent, priority, preference
  and irreversible actions stay with the user. (RFC 0006, RFC 0011,
  `reference/framework-mission-command.md`; verifier 592a-62)

## 10. Pillar 1, context boundaries 4 to 6: sessions, repos, the whole user

### Across sessions

- **P-42.** Give each kind of operational knowledge one home chosen by its
  reader, ship agent-facing knowledge inside the artifact that uses it, and
  store every learning where the next unit of work reads it automatically.
  (592a-7)
- **P-43.** Run every staging area as a measured queue with an owner and a
  deadline in which each captured item is promoted, merged or deleted, and
  keep every cited item at a stable address. (592a-7, 592a-1)
- **P-44.** Build a knowledge store, schema or hook after a manual version
  shows content flowing, give it a writer in the workflow and a metric that
  proves it is filled and read, and alert the user when it stays empty.
  (592a-7, 592a-43)
- **P-45.** Keep working memory (transcripts, scratch, journals, raw tool
  output) in a searchable private store, separate from the curated corpus.
  (592a-7, 592a-45)
- **P-46.** Capture every learning and finding with its evidence (source,
  line, version, run count) and a provenance label, and give every claim a
  citation a skeptic can check. (592a-7, 592a-15)
- **P-47.** Record each harness fact and limit with the version, date and
  source it was verified against and how to re-check it, re-check it on each
  harness release, turn each fact that can break the harness into a check
  that cites its source, and trust the live environment when it and the
  record disagree. (592a-7, 592a-34, 592a-44)
- **P-48.** Keep one tracker of record for each kind of work item, classified
  by harness and component and closed with a stated reason, and give users a
  redacted path to report session problems into it. (592a-7, 592a-9)
- **P-49.** Record each decision once, with an ID, date, the decider's words
  and what it supersedes, and write shipped instructions in the present
  tense, citing decision IDs where an agent resolves a conflict.
  **[decision open]** (592a-13, 592a-41)

### Across repos

- **P-50.** Write every user-scope artifact for any repo, and gate each
  path-scoped artifact on exactly the files it governs. (592a-6, 592a-11)
- **P-51.** Make every runtime-state directory the harness creates in a repo
  ignore itself and scope it to one session or plan, inside a resolved
  project. (592a-1, 592a-42)

### Holistically for the user: every machine, environment, harness and model

- **P-52.** Write each skill and rule once in harness-neutral action
  language, keep each harness's tool names, paths, events and limits in a
  thin adapter, and generate every harness- and OS-specific form from the
  one source or check it against the source. (592a-4, 592a-16)
- **P-53.** Name platform, environment, harness and model as four separate
  axes, each a closed list with one authoritative source. (592a-4)
- **P-54.** Call a harness, platform, environment or model supported when an
  automated acceptance test shows the artifacts load there and shape
  behaviour as intended, publish each one's support tier with the version
  and date verified, and keep an add, deprecate and drop policy per harness.
  (592a-4, 592a-34, 592a-40)
- **P-55.** Deliver the bootstrap (identity, standing orders, skill index)
  automatically at the start of every session and after every compaction on
  every supported harness. (592a-4, 592a-5)
- **P-56.** Detect capabilities from observable state, and report every
  degradation and failure with its reason. (592a-4, 592a-10)
- **P-57.** Keep OS-specific code in thin native entry points and
  package-manager calls, and write OS-agnostic logic once in a
  cross-platform runtime the commander has approved for it (Perl or Python,
  per his 2026-11-14 words). **[decision open]** (592a-4, 592a-10)
- **P-58.** Name model capability tiers in shipped artifacts, and keep model
  IDs and their context sizes in one governed table checked against the
  models in use. (592a-5, 592a-11)

## 11. Work method, pillar 2 and pillar 3

### Work method

- **P-59.** Run work as a chain of named stages, each with a trigger, an
  output document and one handoff, starting non-trivial work with an intake
  that draws out the why, lays out approaches with a recommendation and
  secures the user's approval of a design sized to the work. (592a-14)
- **P-60.** Give every fix, review and CI loop a round cap with escalation to
  a stronger model, scope each re-review to the open findings, and turn
  whatever is open at the cap into recorded rulings for the user.
  **[decision open]** (592a-8, 592a-14)
- **P-61.** Decide what the plan and the evidence settle, record each
  decision taken on the user's behalf with what, why and its cost if wrong,
  deliver the complete list when the work ends, and bring intent, priority,
  preference and irreversible actions to the user. (592a-8, 592a-14)
- **P-62.** Measure delegation, review stages and methodology changes by
  outcomes (defects caught, rework, wall time, cost and the user's minutes)
  against a baseline, publish variance and negative results, and retire
  process that stops paying. (592a-8, 592a-43)
- **P-63.** Give every measured debt item and every design an owner, a date
  and the check that keeps it fixed, and ship or withdraw it within a fixed
  window. (592a-1, 592a-13)
- **P-64.** Before rewriting a structure, trace why it exists and what it
  replaced, then move its load-bearing text verbatim and prove with a move
  map that every sentence arrived. (592a-13, 592a-41)
- **P-65.** Run every comparison with another project through one
  documented, repeatable process: charter, self-baseline, evaluation model,
  cited evidence, independent verification, a disposition with owner and
  trade-off, and a recalibration date. (592a-15)
- **P-66.** Draw every loop and non-obvious decision as a diagram in one
  fixed convention, and write linear steps as numbered lists. (592a-14)

### Pillar 2: tool lifecycle management

- **P-67.** Evaluate, install, configure, update and retire every managed
  tool through one governed lifecycle with the same gates and health flags
  on every supported OS. (592a-16, 592a-40)
- **P-68.** Use what the harness platform provides natively, and retire
  aitools' own mechanism promptly when the platform ships the capability.
  **[decision open]** (592a-13, 592a-44)
- **P-69.** Reuse a maintained tool that passes /tool-eval for a capability
  the ecosystem already provides, and record each build-or-reuse decision.
  **[decision open]** (592a-16)
- **P-70.** Record every vendored or ported artifact with its upstream,
  exact commit, content hash and licence obligations, detect drift from it,
  and port ideas in aitools' own words, with attribution wherever text is
  ported. (592a-38)

### Pillar 3: provisioning, sync, release and security

- **P-71.** Deliver harness content through each harness's own install
  mechanism where one exists, write into the user's configuration only what
  that mechanism leaves to aitools, state the reason for each write, and
  measure the delivery code per supported target. **[decision open]**
  (592a-5, 592a-34)
- **P-72.** Make every artifact loadable and testable from a working tree in
  an isolated environment. (592a-5)
- **P-73.** Install every machine from an immutable, tagged release ref by
  default, from a clean copy separate from any development clone, with
  unreleased work on an explicit opt-in channel and rewrites integrated on
  their own branch until release. **[decision open]** (592a-2, 592a-3,
  592a-13)
- **P-74.** Cut every release with one codified procedure, separate from
  daily sync, that promotes integration to release, has the pipeline cut the
  tag and release on the commander's order, verifies a clean end-to-end
  install on every supported platform, and writes release notes for the
  person installing. **[decision open]** (592a-2, 592a-3)
- **P-75.** Declare the version once, generate or check every manifest, tag
  and release note against it, and stamp every deployed copy with its
  release, commit and dirty flag. (592a-2, 592a-3, 592a-42)
- **P-76.** Treat the version number as a contract: a change to a
  user-facing name, path, command, schema or deployed location bumps the
  major after a deprecation announced one release ahead, and every
  deprecation carries a date that is kept. (592a-3, 592a-13)
- **P-77.** Pair every install path with a documented, tested update and
  uninstall path, and ship every structural change with a per-machine
  migration that detects the old layout, shows the full plan, asks before
  changing anything, leaves a pointer at the old location and announces in
  session what changed. (592a-13, 592a-42)
- **P-78.** Gate every merge on required checks that run in the shared
  pipeline on every supported platform, and state each branch and merge rule
  once, enforced by the repository's rulesets for agents and people alike.
  **[decision open]** (592a-2, 592a-3, 592a-36)
- **P-79.** Spend pipeline time in proportion to risk: static gates on every
  change, costly evals on a schedule or on demand, superseded runs cancelled
  and every job time-limited. (592a-2)
- **P-80.** Make each commit and pull request one reviewable purpose with a
  message that says what changed and why, base every pull request on the
  integration branch, and undo with revert. (592a-3)
- **P-81.** Keep all measurement on the machine by default, and make any
  outbound telemetry opt-in, documented and tested for exactly what it
  sends. (592a-10, 592a-36)
- **P-82.** Threat-model every path by which repository content becomes
  agent instructions or code running on a user's machine, run hooks from
  installed code only, and give each component that handles untrusted input
  a written threat model with one regression test per finding. (592a-36;
  issues #196, #197)
- **P-83.** Pass anything derived from a session through a documented
  redaction step before it leaves the user's private space. (592a-36, 592a-37)
- **P-84.** Disclose on every agent action visible outside the machine the
  agent, model and harness version that produced it and the person who
  approved it. (592a-9)
- **P-85.** Detect other harness packages a user already runs, such as
  superpowers, keep each plugin choice per plugin, and document how aitools'
  instructions and theirs combine. **[decision open]** (592a-39; issue #198)

## 12. Open decisions

Each needs the commander's ruling; until then the current rule stands. The
study report gives each one's evidence and a suggested answer.

| Principle | What it would change |
|-----------|----------------------|
| P-03 | The glossary's "The Commander" and D-DEL6's wording become role words |
| P-04 | The "Template sync" mirror becomes an override layer |
| P-15 | A behaviour-evidence gate alongside D-DEL5 review-after |
| P-21 | Where carry-forward state lives (dotprofile or a new private repo) |
| P-23, P-49 | How decision tables and the prompt-turn reference and rule are kept |
| P-26 | Batch deletions of superseded trees |
| P-29 to P-31, P-33 | The always-loaded kernel, a measured budget, the prompt-turn hook form and the per-reply turn record |
| P-36, P-37 | Element 2 ("read every rule in full") scaled by mission class |
| P-40 | The reviewer moves to the delegating agent (D-DEL4, duty 2) |
| P-41 | Model per role |
| P-57 | D-ENV0 re-scoped for OS-agnostic logic |
| P-60 | Capped loops beside prompt-turn items 8.7 and 9.6 |
| P-68, P-69, P-71 | Platform-native delivery and reuse beside the 2026-10-26 delivery paths |
| P-73, P-74, P-78 | Release channels, pipeline-cut tags, required checks and the Channel exception |
| P-85 | Coexistence with plugins a user already runs |

## 13. Ledger of earlier principles

aitools 1.x had a "Design Principles" section in CLAUDE.md from 2026-03-13
(commit 03933a53) to 2026-03-28, when the "Do What Feels Right" rewrite of
CLAUDE.md replaced it. This ledger keeps them (592a-41).

| Earlier principle (2026-03) | Status in 2.0 | Where it lives now |
|-----------------------------|---------------|--------------------|
| Three-layer governance | Kept | P-11, P-12 |
| Ambiguity is a defect | Kept | Session RFIs, P-46 |
| Full context, not token budgeting | Kept, open beside P-29 and P-30 | User CLAUDE.md; section 12 |
| Specs vs state | Kept | P-21, P-22 |
| Separate tool harnesses, no parity | Superseded by one source for heterogeneous harnesses (2026-11-06; 2026-12-09) | P-52 |
| End users are developers | Revised: built for other users to adopt | Section 1 |
| Skills as enablement | Kept | P-24 |
| Process discipline as work product | Kept | The prompt-turn checklist, P-59 |
| Document intent | Kept | Intent statements, P-02 |
| Provenance-aware knowledge | Kept, rebuilt on measured flow | P-44, P-46 |
| One principle: do what feels right (RFC 0004 v3) | Kept as the stance behind section 3 | Section 3 |

## 14. Sources

- Study report: `plans/aitools-2.0/superpowers-study.html` (published as a
  private claude.ai artifact).
- Workflows: 592a-W1 (16 studies, 16 verifiers, completeness critic),
  592a-W2 (12 gap missions, 11 verifiers), 592a-W3a (consolidation, 2
  verifiers), session bdf7d5c4, 2026-12-08 to 2026-12-09.
- Issues filed for 2.0: nobul-tech/aitools #196 to #202.
