# RFC 0011: Structured running estimates, mission briefs and after action reviews

**Intent**: **Purpose**: Specify, as normative text, the three structured
documents the harness uses to brief, report and track work: the mission
brief, the after action review (AAR) and the running estimate. Specify the
`/brief` skill and the brief rule, through which an agent prepares a
mission brief with the commander before any plan is written. Specify the
documents' schemas, their files and names, the SQLite store every agent
writes to, the delegation duties that carry them, and their security
requirements. Settle the design points issue #180 left to this RFC.
**Scope**: The brief's nodes and entries, the `/brief` skill and the brief
rule, the AAR and running-estimate schema (nodes, item types, fields), file
locations and naming, the store and write rules, the schema 4 to 5
migration and version skew, validation, cross-platform and security
requirements, the delegation duties, and the points settled here. NOT the
commander's decisions themselves, which this RFC cites and does not reopen
(issue #180 section 1 and session 86d6da03; appendix A shows where each is
carried). NOT a plan or the specified tasks of one (a plan is produced from
a brief, 3.3.9). NOT the doctrine research (the issue comment "Doctrine
behind the design"). **Audience**: Whoever implements issue #180; every
agent that runs a `/brief` session, writes a plan from a brief, or writes
or reads a brief, an AAR or a running estimate; the commander, reviewing
the points settled here.

v1.0 (2026-11-16), session dbd05b0c.
v1.1 (2026-11-16), session dbd05b0c: corrected after four independent
verifiers (missions 874d-3 to 874d-6). It now covers: plain list nodes
versus item nodes; the `fact` type; the full v4 to v5 mapping; version skew;
one SessionEnd job; the scope of `--session`; definitions of `<repo>`, the
record's date and project, and a session; the security exposure in the
public repo; appendix A. The settled points (section 4) are extended to
S-25.
v1.2 (2026-11-16), session dbd05b0c: the commander's answers of L3394,
L3479 and L3589 (D874d-54 to D874d-70). The brief's `rules[]` and
`skills[]` become `artifacts[]` (D874d-65); the brief drops `ambiguities`,
`access`, `name_prefix` and `duties`, and `return` becomes a structured
`deliverables[]` (D874d-70); S-18 and S-19 are accepted (D874d-55, D874d-56);
standing duties stay out of the brief (D874d-64); other repos receive
`.git/info/exclude` entries (D874d-58); no WP-0 verdict is kept
(D874d-68). Also: BCP 14 key words where a rule had none, the issue's
ASM and AMB ids marked as such, the delegation guards' check of the
brief path, and the `<project>` definition.
v1.3 (2026-11-16), session dbd05b0c: the briefs directory (D874d-71 to
D874d-74, the commander's prompt of L4045). A brief resides in the session
scratch directory by default; a brief whose mission outlives its session
resides, on the commander's order, in the tracked `<repo>/briefs/` (3.3.1,
3.3.1a).
v1.4 (2026-11-16), session dbd05b0c: the language, reviewed line by line
against RFC 2119, RFC 8174 and requirement-quality practice by missions
874d-7 (normative language and requirement quality) and 874d-9 (an
implementer's reading); their proposals are applied, merged where both
touched a line. The route to `main` of a brief in the briefs directory is
deferred by the commander (D874d-76).
v1.5 (2026-11-16), session dbd05b0c: consistency and formal register,
reviewed line by line by mission 874d-11 (the relaunch of 874d-8, which an
API safeguard stopped); its proposals are applied, and the session agent's
own pass. Decisions D874d-75 to D874d-77 (L4523).
v1.6 (2026-11-16), session 86d6da03: the specified task (ST) replaces the
work package (WP) (D0036-3): its definition, its id `ST<sid4>-<n>` and its
provenance in the mission command framework (section 2), its batch ids
(3.8, S-27), and every plan reference renamed. The brief of the
implementing mission keeps its provenance when another session carries it
out (3.3.1a, D0036-2), and the derived `missions[]` finds such a brief by
its mission name (3.5.4). Appendix A lists the decisions of session
86d6da03; R0036-7 and R0036-8 are open (section 9).
v2.0 (2026-11-27), session 86d6da03: the mission brief is rewritten as the
product of a `/brief` session, a question-and-answer session between the
commander and an agent, prepared before a plan and used by an agent to
produce one (D0036-4 to D0036-8, D0036-11 to D0036-13). The brief has six
nodes, `objectives`, `rfis`, `decisions`, `assumptions`, `constraints` and
`deliverables`, each entry a number with a text (an RFI: a number, a
question and an answer), and only `objectives` is required (3.3). The
`/brief` skill and the brief rule are specified (3.3.7, 3.3.8), and how a
plan cites a brief (3.3.9). The brief no longer shares the item schema of
the AAR and the running estimate (3.1). The implementing mission's brief
and its plan are deleted (D0036-10), so every reference to them is removed
(section 8). Settled points S-28 to S-34 are added.

| Field | Value |
| ------- | -------- |
| **RFC** | 0011 |
| **Title** | Structured running estimates, mission briefs and after action reviews |
| **Version** | v2.0 |
| **Author(s)** | Session agents dbd05b0c and 86d6da03, with the commander (Jose) |
| **Status** | Proposed |
| **Created** | 2026-11-16 |
| **Updated** | 2026-11-27 |
| **Issue** | [nobul-tech/aitools#180](https://github.com/nobul-tech/aitools/issues/180), body v5.6 |
| **Session** | dbd05b0c-2365-4159-9976-bc64a2af874d (v1.0 to v1.5); 86d6da03-bd3d-4a3b-9b47-bf0297936036 (v1.6, v2.0) |
| **Plan** | None. The plan and the brief of v1.x were deleted (D0036-10); a new plan is produced from a brief (3.3.9) |
| **Related** | RFC 0005-v2 (session intelligence), RFC 0006 (delegation), RFC 0010 (Python and SQLite engineering) |

---

## Abstract

This RFC specifies three documents:

- the **mission brief**: what the commander wants done, prepared with him in a `/brief` session before any plan is written: the objectives, the questions the agent asked and his answers, the decisions, assumptions and constraints, and the deliverables. An agent produces the plan for execution from it;
- the **after action review (AAR)**: what a delegate did against its brief, returned as its hand-back;
- the **running estimate**: the session's living record, written by every agent in the session.

It specifies:

- the `/brief` skill, which guides the commander through the question-and-answer session, and the brief rule, which says when to run it;
- where each document lives and how each is named;
- the SQLite session DB every agent writes to, and how each kind of agent writes there;
- how the store migrates from schema 4 without data loss or version skew;
- the delegation duties that make delegates produce and read these documents;
- which documents are kept out of a project repo, since the aitools repo is public.

It states as normative text the commander's decisions recorded in issue #180 (D874d-1 to D874d-77) and in session 86d6da03 (D0036-1 to D0036-13, appendix A), and settles the points that issue left to this RFC (section 4).

---

## Status of this memo

**Proposed.** This RFC is normative for the implementation of issue #180.

- **The commander's decisions** cited as `D874d-<n>` (issue #180) and `D0036-<n>` (session 86d6da03, appendix A) are fixed. This RFC does not reopen them, and appendix A shows where each one is carried. The implementer MUST raise each point it finds unclear with the commander as a session RFI with a suggested answer.
- **Points this RFC settles itself** are marked "Settled by this RFC" and listed in section 4. They are written as a version and listed under "Review after" for the commander's review (D-DEL5).
- **Precedence.** A mission brief is part of the delegation prompt and briefing, which D-DEL6 ranks above harness documents such as this RFC. A delegating agent MUST write each brief to agree with this RFC. A delegate that finds its brief in conflict with this RFC MUST follow the brief, which D-DEL6 ranks higher, and MUST report the conflict in its AAR as an ambiguity (3.4.5).

---

## 1. Motivation

- **No structured hand-back.** A delegate hands back a free-text list (`/delegate` "Final response shape" before v2.6). Nothing in it records what the delegate was told, what it did differently, or what it saw and left alone. Issue #177 (question 2) found that what a delegate learns after its merge has no home.
- **No structured running estimate.**
  - The estimate exists as a stub, `.aitools/channel/running-estimate.json`, and a template that no code reads.
  - The session DB (schema 4) holds intelligence items but no brief, AAR or estimate.
  - RFC 0005-v2 section 4 lists the mission brief and the running estimate as gaps: briefings ("Structured or freeform TBD") and the running estimate ("Aggregate from session DB").
- **No structure for the mission brief.** RFC 0006 section 4 (P1, briefing-first pattern) measured delegation quality, scored out of 5.0, rising from a range of 2.0 to 3.4 to a range of 4.0 to 4.8 once a shared briefing file was written, but never gave that file a structure.
- **A brief written from its plan.** The brief of v1.x was written by the delegating agent after the plan existed. The implementing mission's brief (session dbd05b0c, version v1.4 of session 86d6da03) pointed into the plan by line number for its objectives and constraints, and carried none of the work: no batch, no file, no deliverable below the PR. The commander, session 86d6da03 L1477: "the brief should not be using plan file references with line numbers.  thats a mess." and L1491: "a brief should come before the plan".
- **The commander's objective.** For issue #180: "implement structured running estimates, briefings, aars".

---

## 2. Terminology

- **Requirements language:** The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in BCP 14 ([RFC 2119](https://www.rfc-editor.org/rfc/rfc2119), [RFC 8174](https://www.rfc-editor.org/rfc/rfc8174)) when, and only when, they appear in all capitals, as shown here. In lowercase, these words have their ordinary English meaning. The capitalized NOT in the intent statement at the head of this document follows the intent-statement convention (`/intent-writing` skill) and is not a key word.
- **Governed terms:** the `/glossary` skill defines these terms: mission brief (synonyms: brief, delegate briefing; D874d-18), after action review (AAR), running estimate and deliverable (D874d-37), deviation, process deviation, observation, ambiguity, assumption, fact, operational learning, proposal, blocker, session RFI, delegating agent, delegate, provenance, specified task (ST; D0036-3). This RFC uses them in their glossary meanings. Where this RFC changes a meaning (`mission brief`, `observation`, `assumption`, `artifact`, the session RFI's id), the implementation brings the glossary in line (section 8). The schema's nodes and fields have no glossary entries at present (D874d-66).
- **Commander and user:** the `/brief` skill runs "between the user and an agent" (D0036-8). In the aitools harness the user is the commander, and this RFC writes "the commander".
- **`/brief` session:** the question-and-answer session between the commander and an agent that the `/brief` skill guides, and that produces a mission brief (3.3.7).
- **Brief entry:** an entry of a brief node. A brief entry is not an item: it carries only the fields 3.3.4 lists (D0036-12).
- **Artifact:** in `source.kind` `artifact`, a file that the harness or a mission uses: a harness artifact (rule, skill, hook, reference, registry) or a mission's working file (plan, specification, transcript, a file it changes). This is wider than the glossary's `artifact`, a harness file (D874d-67).
- **`ASM-<n>` and `AMB-<n>` without a prefix:** in this RFC, such an id names an assumption or an ambiguity of issue #180 section 6, not an item id of a document (3.2.4).
- **Session:** one Claude Code session, identified by its session id. `/clear` starts a new session (a new id, DB and estimate); `/resume` continues the same session (S-25).
- **Session agent:** the agent of the top-level session, the Claude Code session in which the commander works.
- **Delegate:** the glossary's `delegate`, at any level of the chain of command: any agent launched by another agent.
- **`<repo>`:** the session's project root, recorded in the session DB at session start (`session.project_dir`). It is not the current working directory, which can change during a session (S-22).
- **`<project>`:** the project name under which the session's record is filed. When `<repo>` is in a git repository and the common directory that `git -C <repo> rev-parse --path-format=absolute --git-common-dir` prints is named `.git`, it is the base name of that directory's parent, the main worktree, so a session started in a linked git worktree uses its project's name (for example `aitools`). Otherwise (`<repo>` is not in a git repository, or the common directory is not named `.git`, as in a submodule or a bare repository), it is the base name of `<repo>`.
- **`<sid4>`:** the last four hex digits of the top-level session id (for example `874d`). In a specified task's id, they are those of the session in which the specified task was created, which can be an earlier session (below).
- **Session id prefix:** the first 10 characters of the session id, hyphen included (for example `dbd05b0c-2`). In the name of a file, `<session id prefix>` stands for that value, except after a prefix collision (3.6.2), when it stands for the full session id. The session DB, the export and the record (3.8) use the same value.
- **`<mission name>`:** `<commanderid>-<n>-<slug>`, where `<commanderid>` is the last four hex digits of the delegating agent's own id (its session id for the session agent, its agentId for a delegate), `<n>` is a positive integer, and `<slug>` is one or more of the characters `A-Z`, `a-z`, `0-9` and `-` (`/delegate` naming conventions). A brief made in a `/brief` session is named the same way, with the session agent as the delegating agent (3.3.2).
- **Specified task (ST):** a clearly defined block of work that the commander or a delegating agent assigns to a mission, and that the mission must accomplish (D0036-3; the glossary's `specified task`). It groups the batches that ship together; in an aitools plan, each specified task ships as one PR, its deliverable. Its id is `ST<sid4>-<n>`, numbered as session RFIs and decisions are: `<sid4>` is the last four hex digits of the id of the session in which the specified task was created, and `<n>` rises through that session's specified tasks and is never reused. The id does not change when another session carries the task out. For a brief the session agent writes, `<sid4>` equals the `<commanderid>` that begins the brief's mission name and file name. The number is an id, not a sequence; the plan states the order. A batch of a specified task is numbered `<specified task id>.<m>` (3.8). The specified task replaces the work package (WP), which is not used (D0036-3). Provenance: US Army doctrine, "specified task – (Army) A task specifically assigned to a unit by its higher headquarters. (FM 5-0)" (FM 1-02.1, *Operational Terms*, 30 May 2026, p. 83), adopted through the mission command framework (`reference/framework-mission-command.md` v1.1; `/frameworks` skill). It is written in full or as ST, never shortened to "task", a word that in Claude Code also names the todo-list and background-task tools (`TaskCreate`, `TaskList`, `TaskUpdate`, `TaskStop`).
- **Session scratch directory:** `<repo>/.scratch/session-<session id>/` of the top-level session, written `<session scratch dir>` in path patterns.
- **Session DB:** the SQLite file of one top-level session, `<repo>/.aitools/sessions/<session id prefix>.db` (3.6.1).
- **Briefs directory:** `<repo>/briefs/`, the tracked directory that holds the mission briefs whose missions outlive the session that wrote them (3.3.2).
- **Hand-back:** the final message of a delegate to its delegating agent, which is its AAR (D874d-47); not a `handoff` of a session (glossary).
- **Schema 5 ships:** `aitools` has deployed, on the machine where the session runs, a `harness-db.py` that writes schema 5, together with the hooks that call it (3.6.12).
- **Abbreviations:** AAR, after action review; AMB, ambiguity (the issue's id prefix); ASM, assumption (the issue's id prefix); BCP, Best Current Practice; CLI, command-line interface; DB, database; DDL, data definition language; hex, hexadecimal; id, identifier; JSON, JavaScript Object Notation; OL, operational learning (an item id prefix); PR, pull request; RFC, Request for Comments; RFI, request for information (a session RFI, in the glossary's sense); SHA, Secure Hash Algorithm (the identifier of a commit); SITREP, situation report; SPOTREP, spot report; ST, specified task (above); URL, uniform resource locator; UTC, Coordinated Universal Time; WAL, write-ahead logging. The doctrine references TC, ADP, FM and AR are the US Army's Training Circular, Army Doctrine Publication, Field Manual and Army Regulation.
- **Identifier families:** `D874d-<n>` is a decision of the commander recorded in issue #180, and `D0036-<n>` one he made in session 86d6da03 (both in appendix A); `D-DEL<n>` is a decision of the delegation rule (`shared/rules/delegation.md`); `S-<n>` is a point settled by this RFC (section 4); `R<sid4>-<n>` is a session RFI (3.2.4); `ST<sid4>-<n>` is a specified task (above), and `<specified task id>.<m>` one of its batches (3.8); `L<n>` is line `<n>` of the transcript of session dbd05b0c, or of session 86d6da03 where the citation names that session. In running text, an id that cites its record is plain text; a pattern or a field value is in code format.
- **Empty:** a string described as empty holds `""`. No field of these documents holds `null`. A list node with no entries is `[]`; 3.4.2 and 3.5.2 require every top-level key of an AAR and an export to be present, and 3.3.3 lets a brief's optional nodes be absent or `[]`.

---

## 3. Specification

### 3.1 Three documents, two schemas

3.1.1. The AAR and the running estimate MUST share one schema: the schema files (3.7.1) MUST define each item type and each plain entry once, and both documents MUST give an item type or a plain entry the fields and meaning that 3.2 defines. The node `provenance` is the exception: each of the two documents gives it the fields that 3.4.3 and 3.5.2 define for it. The mission brief has its own schema: its entries carry only the fields that 3.3.4 lists, and they are not items (D0036-12).

3.1.2. Each document uses the nodes marked below. A document MUST NOT contain a node it is not marked for.

| Node | Mission brief | AAR | Running estimate |
| --- | --- | --- | --- |
| `provenance` | | yes | yes |
| `intent` | | | yes (the session's) |
| `objectives` | REQUIRED, one or more: `{number, text}` | + status, how, deviation_refs, observation_refs, deliverables | the session's, + status, how, deviation_refs, observation_refs, deliverables |
| `rfis` | OPTIONAL: `{number, question, answer}` | yes | yes |
| `decisions` | OPTIONAL: `{number, text}` | | yes |
| `assumptions` | OPTIONAL: `{number, text}` | + end state | yes |
| `constraints` | OPTIONAL: `{number, text}` | | |
| `deliverables` | OPTIONAL: `{number, text}` | inside each objective only, not a top-level node (3.2.6) | inside each objective only, not a top-level node (3.2.6) |
| `ambiguities` | | found, how resolved | yes |
| `deviations` | | yes | yes |
| `observations` | | yes | yes |
| `operational_learning` | | new | yes |
| `proposals` | | yes | yes |
| `missions` | | | derived (3.5.4) |
| `assessment` | | | yes |

3.1.3. The table in 3.1.2 does not mark the following nodes, so 3.1.2 prohibits them; this clause records the decisions that removed them. No document has a `facts` (D874d-32), `report_at_once_if` (D874d-26), `meta` (D874d-19) or `findings` (D874d-22) node. A mission brief also has no `provenance`, `identity`, `intent`, `operational_learning` or `artifacts` node (D0036-11; `artifacts` had replaced `rules` and `skills`, D874d-65); no `conflict_priority` and no `permissions` node, because `/delegate` documents the standing duties (D874d-64); and no `ambiguities`, `access`, `name_prefix`, `duties` or `return` node (D874d-70). The content of the removed brief nodes is carried elsewhere: an ambiguity resolved before the brief is complete is an RFI with its answer, or a decision; the scratch directory, the paths a delegate is permitted to write, the files it reads, the sources that are not files and the name prefix (D-DEL1) are in the delegation prompt (3.3.10); an action required or forbidden is a constraint; and what the mission is to produce is a deliverable.

3.1.4. `provenance` is the header of the AAR and of the running estimate (D874d-29). It records what the document is, who wrote it, when, and for which session and mission. A brief has no `provenance` (D0036-11); its file name gives its mission name (3.3.2), and git history records the writer of a brief in the briefs directory.

3.1.5. Writers SHOULD emit the top-level keys in the order of 3.3.3, 3.4.2 and 3.5.2; a writer whose JSON library cannot preserve that order MAY emit another. Readers MUST accept the keys in any order. *Settled by this RFC (S-16).*

### 3.2 Items and plain entries (AAR and running estimate)

3.2.1. In the AAR and the running estimate, these nodes are **item nodes**: `objectives`, `assumptions`, `decisions`, `ambiguities`, `deviations`, `observations`, `operational_learning`, `proposals` and `rfis`. Every entry of an item node is an item. Every item MUST carry `id`, `type`, `text` and `source` (`source.kind`, `source.location`); it MUST carry `quote` when `source.kind` is `commander`; it MAY carry `severity` only when its type is `deviation` or `observation`; it MUST carry `version`, `agent_id`, `agent_type`, `mission` and `created_at`, except as the second bullet below permits. The common fields are:

```text
id             item id (3.2.4)
type           objective | deviation | observation | ambiguity | assumption | fact |
               decision | operational_learning | proposal | rfi
text           the statement (for a proposal, a one-line summary of `what`; for an rfi,
               its `title`)
version        1 for a new item; + 1 for each later version (3.2.5)
agent_id       who wrote the item (D874d-25): the session id for the session agent,
               the delegate's agentId, "commander", or a hook name
agent_type     session | delegate | commander | hook
mission        the delegate's mission name; empty for the other agent types
source.kind    commander | agent | telemetry | artifact | web
source.location  path:line | commit SHA | URL | transcript path + line
quote          the source text verbatim; REQUIRED when source.kind is commander
               (issue #180 section 3); a credential in it becomes [redacted] (S-24)
created_at     UTC, in the form `YYYY-MM-DDTHH:MM:SSZ`, with an optional fraction of 1 to 6 digits (3.7.2)
severity       critical | high | medium | low   (OPTIONAL on deviation and observation items; MUST NOT appear on other types)
```

- Who *wrote* an item is `agent_id`. Who *said* it is `source.kind` with `quote`.
- In an AAR, an item MAY omit `version`, `agent_id`, `agent_type`, `mission` and `created_at`. An omitted `version` is the integer 1 (`provenance.version` is the document's version string, not an item's). The other omitted fields take the values of `provenance.agent_id`, the agent type `delegate`, `provenance.mission` and `provenance.created_at`. In the session DB, every row MUST carry them (D874d-55, which accepted S-18).
- A writer MUST NOT copy a credential or an access token into a `quote`. When a quoted passage contains one, the writer MUST replace the secret with `[redacted]`; this is the only change a writer MAY make to a verbatim quote. *Settled by this RFC (S-24).*

3.2.1a. The other list nodes of the AAR and the running estimate hold **plain entries**, not items:

| Node | Entry |
| --- | --- |
| `objective.deliverables` (AAR, running estimate) | `{kind, ref, text}` (3.2.6) |
| `missions` (running estimate) | `{mission, brief, agent_id, objectives[] {id, status}}`, derived on export (3.5.4) |

3.2.2. The type-specific fields are listed below. Every listed field is REQUIRED, except a field whose line states when it is present (for example `ref`, "once verified or falsified", and `answer`, "once answered"); a list field (`[]`) MAY be empty.

```text
objective  OBJ-n                 (in an AAR, OBJ-<number> of the brief's objective, 3.4.4)
  text               in an AAR, the brief objective's text verbatim; in a running estimate,
                     the commander's order verbatim (D-DEL8, D874d-13)
  source             who gave it, and where (`source.kind` and `source.location`, 3.2.1)
  status             accomplished | partly | not accomplished          (D874d-23)
  how                a short summary of how it was done, or why not; present unless the objective cites at least one deviation or observation (3.4.4, D874d-23)
  deviation_refs[]   DEV ids
  observation_refs[] OBS ids
  deliverables[]     what it produced, as deliverable entries (3.2.6; D874d-34)

deviation  DEV-n                 acted on: done differently from what was given (D874d-22)
  from.kind          brief | order | plan | rule | spec | standard     (3.2.3)
  from.ref           where: a brief entry by node and number (objective 2, constraint 1),
                     plans/x.md step 3 or a batch such as ST874d-3.4, a rule file and section
  from.text          what it said, verbatim
  text               what was done instead
  cause              initiative | blocker | error                      (3.2.3)
  why                the reason
  effect             on which objectives, and how
  objective_refs[], observation_refs[]

observation  OBS-n               seen, not acted on (D874d-20)
  text               what was seen, without interpretation
  evidence           quoted text, file:line, command output
  incident           true when it is reported as an INCIDENT: marker, otherwise false

ambiguity  AMB-n                 (D874d-14, D874d-17)
  text               the passage, verbatim
  source             the common `source` (3.2.1); its `location` names where: a brief entry, an order, a rule
  readings[]         the meanings it could have
  resolution         the reading acted on
  resolved_by        reason | read | test | delegate | rfi | assumption   (and, for delegate, rfi and assumption, a `ref`: the id of the mission or item that settled it)
  evidence
  status             resolved | open      (for an open ambiguity, the writer MUST also write an rfi item)

assumption  ASM-n                (D874d-15; in an AAR, ASM-<number> of the brief's assumption)
  text
  status             unverified | verified | falsified
  confidence         low | moderate | high
  evidence           what verified or falsified it
  impact_if_false
  ref                (once verified or falsified) the id of the item that settled it: for a
                     falsified assumption, the contradicting observation ('invalidated'); for
                     a verified assumption, a fact in the session DB ('validated'). No document has a facts node (3.1.3), so in a document a `ref` that would
                     point to a fact MAY be empty, and `evidence` carries the support. The terms
                     'invalidated' and 'validated' follow the glossary's lifecycle (D874d-43).

fact  FACT-n                     a session-DB type kept by D874d-43; no document node lists
                                 facts (D874d-32); an assumption's `ref` MAY point to one
  text, evidence

decision  D<sid4>-<n>, or the id the decision has in its own record (for example D-DEL6)
  text, decided_by, date, quote (empty when `decided_by` is not the commander),
  status             decided | implemented | verified | deferred | reversed | superseded
  superseded_by[]    {decision, part}: the decision that supersedes it, and the part
                     ("whole", or the part named) (D874d-56, which accepted S-19).
                     A writer MUST set status to superseded only when the whole decision
                     is superseded; for a decision superseded in part, it MUST keep the
                     status and MUST name the part in superseded_by[].part

operational_learning  OL-n       (its own node, D874d-29)
  text               what worked, what failed, what to do differently
  deviation_refs[], observation_refs[]

proposal  PRO-n                  (barrier analysis: D874d-1; no owner, no timeline: D874d-24)
  what, why          `why` also cites the other sources that the proposal rests on
  barrier_analysis   would it have prevented the deviation or the issue?
  affected[]         files, rules, decisions it would change
  deviation_refs[], observation_refs[]
  disposition        proposed | accepted | rejected | deferred      (a writer MUST set proposed;
                     only the commander's decision changes it)

rfi  R<sid4>-<n>                 (D874d-41; a delegate's provisional id: 3.2.4)
  title, question (with its context), suggestion, answer (verbatim, once answered),
  status             open | answered | withdrawn
```

3.2.3. `deviation.from.kind` and `deviation.cause` take these values (D874d-29):

| `from.kind` | What the agent deviated from |
| --- | --- |
| `brief` | The mission brief: an objective, a decision, a constraint or a deliverable, or the answer to one of its RFIs |
| `order` | An order given during the mission, outside the brief: the commander's prompt, or a message from the delegating agent |
| `plan` | The steps or the sequence of a plan the work follows; a deviation of this kind is a process deviation (D874d-21) |
| `rule` | A rule, a standing order, a CLAUDE.md file, or a skill's mandated process |
| `spec` | A specification that the work product is required to meet: a reference document, a schema, an interface contract, a test expectation |
| `standard` | An outside authority: official tool documentation, a language or style standard, doctrine |

| `cause` | Meaning |
| --- | --- |
| `initiative` | The agent chose to deviate, within the commander's intent (disciplined initiative) |
| `blocker` | The given course could not be followed; a denied write is a blocker. The agent that meets a blocker MUST report it, with a recommended course of action, as soon as it meets it, not only in its AAR (D-DEL9): a delegate sends it to its delegating agent (in Claude Code, with `SendMessage`), and the session agent MUST report it to the commander in its reply |
| `error` | Done differently by mistake, and found later |

3.2.4. Item ids are `<TYPE>-<n>`, where `<TYPE>` stands for the item type: `OBJ` (objective), `DEV` (deviation), `OBS` (observation), `AMB` (ambiguity), `ASM` (assumption), `FACT` (fact), `OL` (operational learning) or `PRO` (proposal). Session RFIs are `R<sid4>-<n>` and decisions `D<sid4>-<n>` (D874d-41). A specified task's id, `ST<sid4>-<n>` (section 2; D0036-3), is not an item id: no document node lists specified tasks, `harness-db.py` assigns no ST ids, and a plan names them in text (S-27). The numbers of a brief's entries are not item ids either (3.3.5). *Settled by this RFC (S-7, S-23):*

- In the session DB (schema 5), `harness-db.py` MUST assign the id on insert, inside the insert's `BEGIN IMMEDIATE` transaction (3.6.6), so parallel writers never collide: `<TYPE>-<n>`, `R<sid4>-<n>` for an item of type `rfi` and `D<sid4>-<n>` for an item of type `decision`, where `<n>` is one more than the highest `<n>` already in the DB with that prefix (1 for the first). A writer that records a decision already numbered elsewhere (its record id: a `D874d-<n>` of the issue, a `D-DEL<n>`) passes that id with `--id`; the insert exits 1 when the id is taken.
- In a document, the writer MUST number the items of each type consecutively from 1 (`OBS-1`, `OBS-2`, ...), except that it MAY keep the ids of the record it copies items from, such as the issue's `ASM-<n>` or a brief's numbers (3.4.4), for traceability.
- When a document's items are written into the DB (3.4.8), `harness-db.py` MUST assign each a new id, MUST keep the document's id in `fields.doc_id`, and MUST rewrite each ref that points to an item of the same document to that item's new id; it MUST keep unchanged a ref to an id outside the document (a brief's objective, a session RFI, a decision).
- A delegate that writes the session DB MUST use the `R<sid4>-<n>` ids the DB assigns to its RFIs. In a document whose items are not in the DB (before schema 5 ships, or under 3.4.8's worktree confinement), the delegate MUST number its RFIs `R<mission name>-<n>`, and `harness-db.py` MUST assign `R<sid4>-<n>` when the items are written (the third bullet). Before schema 5 ships, the session agent MUST renumber each such RFI to `R<sid4>-<n>` when it raises it to the commander.

3.2.5. In the session DB, a writer MUST NOT change an item row in place, because provenance is never deleted ("provenance is eternal", the commander, session ddfe01cb, 2026-03-30). A writer that changes an item MUST insert a new row with the same `id` and a `version` one greater than the item's latest version. A brief or an AAR is changed by writing the whole document again (D-DEL5; for a brief, 3.3.7). In the DB:

- The key of an item row is (`id`, `version`).
- A ref points to an `id` and means its latest version. In the DB, refs (the `*_refs[]` and `ref` fields of 3.2.2) are stored only in the `refs` table, never in `fields`; each `refs` row carries the `from_version` of the item version that holds it, and an item's refs are those of its latest version.
- Every reader, including the export, `harness-db.py aar`, the compatibility views (3.6.7) and the derived `missions[]`, MUST read only the latest version of each id.

*Settled by this RFC (S-4).*

3.2.6. A **deliverable entry** in an objective's `deliverables[]` (AAR and running estimate) records what the objective produced (D874d-34):

```text
kind               aar | pr | issue | commit | file
ref                the pointer a reader can open and check: a file's absolute path,
                   a PR or issue URL, a commit SHA; for the AAR, the AAR file's path
                   when one is requested, else empty (the hand-back only)
text               what it is
```

A brief's `deliverables` are brief entries, `{number, text}` (3.3.4; D0036-12), not deliverable entries. A delegate hands back its AAR whatever its brief lists (3.4.1, D-DEL11). *Settled by this RFC (S-26).*

### 3.3 Mission brief and the `/brief` skill

3.3.1. **What a brief is.** A mission brief is a JSON file that an agent prepares with the commander in a `/brief` session, an interactive question-and-answer session between the commander and the agent (D0036-4, D0036-8). An agent uses the brief to produce a plan for execution (D0036-7). The brief therefore comes before the plan: it records what is to be done, not how the plan sequences it. It defines the mission objectives (D874d-12: "The planning brief should define the mission objectives for the delegate."). This is the order of the military decision-making process, in which mission analysis, ending in the mission analysis briefing to the commander, comes before courses of action, plans and orders (FM 5-0, *Planning and Orders Production*, 04 November 2024, 5-27, 5-66 and Figure 5-4).

3.3.2. **Location and name.** The brief's location depends on its lifecycle:

- **Default.** Unless the commander orders otherwise, the agent MUST write the brief to `<session scratch dir>/<mission name>-brief.json` (D874d-36, D874d-42, D874d-73), except as 3.3.10 provides for a delegating agent confined to its worktree. Most briefs serve one mission within one session and are ephemeral.
- **Long lifecycle.** The briefs directory, `<repo>/briefs/`, tracked in git as plans are, holds the briefs of missions that outlive the session that wrote them, such as a mission that implements a roadmap item (D874d-72, D874d-74). An agent MUST NOT write a new brief to `<repo>/briefs/<mission name>-brief.json` without the commander's order, and on the commander's order it MUST write the brief there (D874d-73); a new version of a brief already there (3.3.2a) needs no new order. An agent that expects a mission to outlive its session SHOULD ask the commander to order that placement, in a session RFI (a delegate: in an RFI of its AAR, 3.2.4); it MAY omit the request when the commander has already ruled on that brief's placement.

The file name is the same in both locations. In a `/brief` session, the session agent names the brief's mission (section 2, `<mission name>`) and gives the name to the commander with its first question. *Settled by this RFC (S-29).*

3.3.2a. A brief in the briefs directory is subject to these additional rules:

- The agent that changes it MUST write each change as a new version (D-DEL5) and commit it. Whether such a commit goes to `main` directly, as plans do, or through a PR is deferred by the commander (D874d-76); until the commander decides, the commit reaches `main` the way the commander orders for that change, or else through a PR (aitools `CLAUDE.md`, "Channel exception"). A version MUST reach `main` before any plan is produced or any delegate is launched from it; if it cannot, the agent MUST NOT use it and MUST report the failure to the commander.
- It carries the commander's words verbatim, and committing it to a public repository publishes them. The commander's order to place a brief there constitutes acceptance of that disclosure (section 7).

3.3.3. **Nodes.** The brief MUST be one JSON object whose top-level keys are taken from these six, in this order: `objectives`, `rfis`, `decisions`, `assumptions`, `constraints`, `deliverables` (D0036-11). `objectives` is REQUIRED and MUST hold one or more entries. The other five are OPTIONAL: each MAY be absent, and MAY be `[]` (D0036-11: "All top level nodes are optional except for objectives, which needs 1 or more entry."). A brief MUST NOT have any other key (3.1.3). *Settled by this RFC (S-28): an optional node MAY be absent or empty.*

3.3.4. **Entries.** Each entry of a brief node MUST carry exactly the fields below, and no other (D0036-12):

| Node | Fields | Holds |
| --- | --- | --- |
| `objectives` | `number`, `text` | an objective of the mission, described by its text |
| `rfis` | `number`, `question`, `answer` | an RFI the agent asked in the `/brief` session: the question it asked and the commander's answer |
| `decisions` | `number`, `text` | a decision that binds the mission |
| `assumptions` | `number`, `text` | an assumption the mission rests on |
| `constraints` | `number`, `text` | an action the mission is required or forbidden to take |
| `deliverables` | `number`, `text` | what the mission is to produce |

3.3.5. **Numbers.** *Settled by this RFC (S-29):*

- An RFI's `number` is its session RFI id, `R<sid4>-<n>` (D874d-41), the id under which the agent raised it in the `/brief` session. A decision's `number` is `D<sid4>-<n>` (D874d-41), or the id the decision has in its own record (for example `D874d-49` or `D-DEL6`, 3.2.2).
- The `number` of an objective, an assumption, a constraint or a deliverable is a positive integer, numbered consecutively from 1 within its node.
- A number is never reused in a brief, also when its entry is removed in a later version, so that a plan or an AAR that cites it stays correct.

3.3.6. **Content.**

- An objective's `text` and an RFI's `answer` MUST be the commander's words verbatim where he gave them (D-DEL8, D874d-13). A decision's `text` MUST be the commander's words verbatim where he stated the decision; otherwise it is the agent's statement of a decision that the commander confirmed in the session. *Settled by this RFC (S-30).*
- A brief MUST NOT reference a plan, or any file that is still being edited, by line number (D0036-5: "the brief should not be using plan file references with line numbers.  thats a mess."). It MAY name a file by path, a section by its heading, a commit by its SHA, and a decision, an RFI or a specified task by its id; a transcript line, which never changes, MAY be cited by number. *Settled by this RFC (S-30).*
- A brief holds only content that fits one of its six nodes. Anything else, such as facts or background, goes elsewhere: in a `/brief` session, into an RFI's question as its context; for a delegate, into the body of the delegation prompt (D874d-32, D-DEL12).
- A writer MUST NOT copy a credential or an access token into a brief; it MUST replace one with `[redacted]` (S-24).

3.3.7. **The `/brief` skill.** The `/brief` skill (`shared/skills/brief/SKILL.md`) is the practice of preparing a brief. It MUST instruct the agent to:

1. read, before it asks anything, the commander's order and every source he names or that the order points to (an issue, an RFC, a running estimate, earlier decisions), and never ask what the conversation, a file or one command can answer (prompt-turn checklist item 4.6);
2. guide the commander through a question-and-answer session, asking targeted questions that remove ambiguity, both in what to do and in how to do it (D0036-13): what to do covers the objectives, the deliverables and what is in and out of scope; how to do it covers the constraints, the methods and standards to follow, and what the work must not change;
3. raise each question as a session RFI, numbered `R<sid4>-<n>`, with its context and a suggested answer (prompt-turn checklist item 5); it MAY raise several in one turn;
4. record each RFI in the brief with its question and the commander's answer verbatim (3.3.4, 3.3.6);
5. record what the answers settle as objectives, decisions, assumptions, constraints and deliverables, and read each back to the commander, correcting it until he confirms it (a confirmation brief: "A brief subordinate leaders give to the higher commander immediately after the operation order is given to confirm understanding. (ADP 5-0)", FM 1-02.1);
6. write the brief file after each answer, so that the brief survives a compaction or the end of the session, and write it as a new version when the commander changes an answer (D-DEL5);
7. end the session only when the commander confirms the brief, and leave no RFI without an answer: when the commander defers a question, his deferral is the answer;
8. write no plan in the `/brief` session: the plan is the next step, produced from the brief (3.3.9).

Items 1 and 3 to 8 are *settled by this RFC (S-31)*; item 2 is the commander's decision (D0036-13).

3.3.8. **The brief rule.** The brief rule (`shared/rules/brief.md`) is a user-scope rule, deployed to every repo, that states the governing principle and the trigger directive and holds no practice that belongs to the skill:

- **Governing principle:** a brief comes before a plan, and it is prepared with the commander in a `/brief` session (D0036-7, D0036-8).
- **Trigger directive:** an agent MUST invoke `/brief` before it writes a plan for work the commander orders, when the commander asks for a brief, and when he says `/brief`.

`/delegate` keeps the delegation prompt (D-DEL7) and points to `/brief` for what a brief holds and how it is prepared. *Settled by this RFC (S-32).*

3.3.9. **From brief to plan.** An agent that produces a plan from a brief MUST read the brief in full first, and the plan MUST name the brief's path. The plan MUST cite the brief's entries by node and number (for example "objective 2", "constraint 1", "R0036-25"), never by line number (D0036-5). Every objective and every deliverable of the brief MUST appear in the plan. A point the plan needs that the brief does not settle MUST go back to the commander as a session RFI, and its answer MUST be added to the brief as a new version before the plan relies on it. *Settled by this RFC (S-33).*

3.3.10. **Briefs for delegates.** A delegating agent MUST give every delegate a brief before it launches the delegate (D-DEL10, D874d-27). It writes the brief in the schema of 3.3.3 to 3.3.6, from the brief and the plan it works from; the brief of a delegate is not prepared in a `/brief` session, and its `rfis` node is empty unless the delegating agent raised RFIs with the commander for that delegate. A skill conflict the delegating agent pre-resolved for the delegate (allowed or overridden) is one of its constraints (`/delegate` writing step 6). *Settled by this RFC (S-34).* In the delegation prompt, the delegating agent MUST:

- give the brief's path with the instruction "Before any other work, read your mission brief in full, line by line: `<path>`" (D874d-27);
- carry the mission objectives verbatim, each with its number (D-DEL8, D874d-13);
- tell the delegate to load `/delegate` at start, where its standing duties are documented (D-DEL13, D874d-64);
- give, as `/delegate` prompt elements, what the brief does not hold (D874d-70, D0036-11): the delegate's scratch directory by absolute path (user rule `scratch.md`), the session DB's path once schema 5 ships (3.6.5), the files it reads in full, line by line, and those it only searches when a question comes up, never reading them whole, such as the chain-of-command transcripts (D874d-27; formerly `artifacts[]`), naming a governed registry by its skill, never by its JSON file (`.claude/rules/governed-data-access.md`), the paths it is permitted to write, the sources that are not files with the command to read each, the name prefix `<mission name>-` for every `*.md` file it writes (D-DEL1), and, when one is requested, the path of the AAR file (3.4.7).

Every delegate launched through a workflow (each `agent()` call) MUST be given its own brief, written before the workflow runs, and its prompt MUST give the brief's path. *Settled by this RFC (S-3).*

When the delegating agent knows of a blocker at launch, it MUST state the blocker as a constraint or in the prompt body, and MUST name there each objective the blocker affects, by its number; it MUST NOT add to an objective's verbatim text. The brief has no list of conditions to report at once: reporting a blocker at once is a standing duty (D-DEL9, D874d-26).

A delegating agent SHOULD give a delegate that writes briefs or DB rows a worktree made with `git worktree add`, which does not confine writes, rather than the Agent tool's worktree isolation; it MAY use worktree isolation when the mission requires it, and then the rest of this paragraph and 3.4.8 apply. A delegating agent that cannot write into the top-level session's scratch directory, because worktree isolation confines its writes (ASM-4), MUST write the brief into its own scratch directory, under the same name. The prompt gives that path, and the delegate's AAR names it in `provenance.brief`, so `missions[]` still finds it (3.5.4). *Settled by this RFC (S-9).*

### 3.4 After action review (AAR)

3.4.1. Every delegate MUST end its mission with its AAR as its hand-back message (D874d-47). The AAR MUST be JSON in the AAR schema, in one fenced block, and that block MUST be the last block of the hand-back whose opening line is exactly three backticks followed by `json` and nothing else; the block ends at the next line that is exactly three backticks (D874d-50). Prose MAY precede or follow it. A string inside the AAR MUST NOT contain three backticks in a row.

3.4.2. The AAR MUST be one JSON object whose top-level keys are exactly these, each present even when its list is empty (`[]`): `provenance`, `objectives`, `ambiguities`, `assumptions`, `deviations`, `observations`, `operational_learning`, `proposals`, `rfis`. `objectives`, `ambiguities` and `assumptions` answer "what was supposed to happen" (TC 7-0.1 (2025), 3-2 and 3-7).

3.4.3. `provenance` MUST hold: `document` ("aar"), `schema_version`, `version`, `mission`, `agent_id` (the delegate's own agentId, 3.4.9), `session_id`, `brief` (the brief's path), `created_at`.

3.4.4. `objectives` MUST restate every objective of the brief, verbatim (D874d-13), as an objective item whose id is `OBJ-<number>` of the brief's objective, each with its `status` (`accomplished`, `partly` or `not accomplished`; D874d-23). *Settled by this RFC (S-7).*

- Each objective MUST give `how`, or cite at least one deviation or observation, or both (D874d-23).
- An objective whose `status` is `partly` or `not accomplished` MUST cite in `deviation_refs` at least one deviation that explains the shortfall.
- `deliverables` MUST list what the delegate produced for it, as deliverable entries (3.2.6; D874d-34).
- `assumptions` MUST report the end state (verified, falsified or unverified) of each assumption of the brief, as an assumption item whose id is `ASM-<number>` of the brief's assumption, and MAY add the assumptions the delegate itself made.
- The delegate MUST record as a deviation with `from.kind` `order` each file the delegation prompt told it to read in full that it did not read in full.

3.4.5. The delegate MUST record what the old hand-back carried as free-text lines in these nodes (D874d-29, D-DEL11):

- a `WRITE_BLOCKED` denial becomes a deviation with cause `blocker` and `from.kind` `rule`, reported as 3.2.3 requires (D-DEL9);
- a `CONFLICT:` line becomes an ambiguity whose readings are the conflicting instructions, resolved by the D-DEL6 tier that won;
- an `INCIDENT:` marker becomes an observation with `incident: true`;
- a PR URL or a file becomes a deliverable entry of the objective it serves (3.2.6).

A delegate MUST record in its AAR what it learns after its merge as observations or operational learning (D874d-5).

3.4.6. When a blocker stops an objective, the delegate MUST record it in its AAR as follows, the last two only when their conditions hold:

- the objective's status is `partly` or `not accomplished`;
- a deviation with cause `blocker` explains it;
- an assumption has `status` `falsified`, if a wrong assumption caused it;
- a proposal or an RFI, if only the commander can clear it.

The delegate MUST also report the blocker when it meets it, with a recommended course of action, not only in its AAR (D-DEL9; 3.2.3).

3.4.7. A delegate MUST write an AAR file if, and only if, its delegation prompt requests one, and MUST write it at the path the prompt names, holding the same JSON as the hand-back. A delegating agent that requests a file MUST name `<session scratch dir>/<mission name>-aar.json`, or, when it wrote the brief to its own scratch directory (3.3.10), `<mission name>-aar.json` in that directory (D874d-47).

3.4.8. Once schema 5 ships:

- the delegate MUST write every item of its AAR as a row in the session DB when it records the item, not at hand-back, except as the third bullet of this clause provides;
- the delegate SHOULD produce its hand-back from its rows (`harness-db.py aar`, 3.6.10); it MAY write the hand-back without the verb when the verb fails, and MUST then record the failure as a deviation;
- a delegate that cannot write the session DB because worktree isolation confines its writes (ASM-3) hands back its AAR only. Its delegating agent, which receives the AAR, MUST then write each AAR item the DB does not already hold, with `agent_id` from the AAR's `provenance.agent_id` and the ids rewritten (3.2.4). An AAR item is already held when a row has the same `agent_id` and either the same `id` (an AAR rendered from the DB by `aar`) or a `fields.doc_id` equal to the item's id (an item written earlier from a document). *Settled by this RFC (S-9, S-23).*

3.4.9. A delegate MUST try these methods, in this order, to find its own agentId (D874d-33):

- the file `subagents/agent-<agentId>.meta.json` in the `subagents/` directory of the top-level session (`~/.claude/projects/<project-dir>/<session id>/subagents/`, `/delegate` "Claude Code specifics"), found by searching that directory for the file whose `description` starts with its mission name. This file exists while the delegate runs (observed for background delegates, 2026-11-16);
- a `TaskStop` error that names the caller's id;
- its parent session's transcript (`/delegate` "Claude Code specifics").

The delegating agent MUST record the agentId the launch returns. A delegate that finds its agentId by none of them MUST set `provenance.agent_id` to `""` and MUST NOT write the session DB; its delegating agent MUST then write its items (3.4.8) with the agentId the launch returned (ASM-1). These methods are verified for the Claude Code harness only; an implementer MUST NOT rely on them in another harness or environment (Claude Code web, Cursor CLI, Cursor cloud agents) until it has tested them there and recorded the result (D874d-33).

### 3.5 Running estimate

3.5.1. There is one running estimate per session (D874d-8). It lives in the session DB (D874d-35); the session agent and every delegate write it directly, except as 3.4.8 (a delegate confined to its worktree) and 3.6.11 (before schema 5 ships) provide. It is not shared across sessions (D874d-9).

3.5.2. Its export MUST be one JSON object whose top-level keys are exactly these, each present even when its list is empty (`[]`): `provenance`, `intent`, `assessment`, `objectives`, `missions`, `assumptions`, `decisions`, `ambiguities`, `deviations`, `observations`, `operational_learning`, `proposals`, `rfis`.

```text
provenance           document "running-estimate", schema_version, version, session_id,
                     session_db, maintainer (the session agent's id, which is the session id), created_at, updated_at
intent               {text, main_effort}: the commander's intent for the session and its
                     main effort
assessment           the session agent's judgment of whether the session is proceeding
                     according to the commander's intent, and why
                     (FM 1-02.1 "running estimate"; FM 5-0 table C-1 item 6)
objectives[]         the session's objectives (the items of type objective whose `mission`
                     is empty; a delegate's objectives appear only in `missions[]`): the
                     commander's orders verbatim, with the transcript line, + status, how,
                     deviation_refs, observation_refs, deliverables
missions[]           derived on export (3.5.4)
assumptions[], decisions[], ambiguities[], deviations[], observations[],
operational_learning[], proposals[], rfis[]: every agent's items of these types,
                     latest versions (3.2.5)
```

3.5.3. Once schema 5 ships, the session agent MUST review `intent`, `main_effort`, `assessment` and the session's `objectives` at each prompt turn and after each hand-back, and MUST write each one whose value has changed. *Settled by this RFC (S-2):*

- `intent`, `main_effort` and `assessment` are columns of the `session` table (`main_effort` is stored in the v4 column `schwerpunkt`, the German word for the main effort, which keeps its name because RFC 0010 never removes columns; `intent` and `assessment` are added), set with `harness-db.py estimate set`, which writes nothing when the value is unchanged; each change adds a `version_history` row whose `version` is the highest plus 1 and whose `changes` names the column and its new value.
- The implementation adds this duty to item 12 of the prompt-turn checklist (section 8).
- Before schema 5 ships, the session agent writes none of them to the DB (3.6.11).

3.5.4. `missions[]` MUST be derived on export (`harness-db.py export`); writers MUST NOT write it. It has exactly one entry per mission name found in either of: each `*-brief.json` in the session scratch directory, and each mission name on the session's rows. Each entry is `{mission, brief, agent_id, objectives[] {id, status}}`. `brief` is the path of the brief found, looked for in this order: the session scratch directory; the briefs directory, as `<repo>/briefs/<mission name>-brief.json`; any other `.scratch/session-*/` directory under `<repo>`, at any depth, as `<mission name>-brief.json` (3.3.10). A brief has no `provenance` (3.1.4), so it is found by its mission name alone. `brief` is `""` when rows exist but no brief is found; `agent_id` and the statuses are read from the rows whose `mission` is that name (latest versions, 3.2.5), `agent_id` `""` when there are none.

3.5.5. At session end, one detached job, started by `harness-db-sessionend.sh`, MUST run these steps in this order; when the session DB is missing or below schema 5, it MUST run none of them and record that as a failed step (below):

1. export the estimate to `<repo>/.aitools/channel/estimates/<session id prefix>.json`, untracked (D874d-44, D874d-52): the aitools `.gitignore` MUST list `.aitools/channel/estimates/`, and in other repos the exclude entry for `.aitools/` covers it (section 7);
2. copy it to `<dotprofile>/running-estimates/<project>/<YYYY-MM-DD>_<session id prefix>.json`, where the date is the session's start date in UTC, from the session DB (D874d-52, D874d-53). `<dotprofile>` is the dotprofile repo as `ait-harvest.py archive` resolves it; when none is configured or it is not a git repository, the job MUST skip steps 2 and 3 and record them as failed steps (below);
3. commit and push the dotprofile's `main` (D874d-51).

The job MUST also:

- run detached, because Claude Code gives SessionEnd hooks a 1.5-second default timeout (`reference/tool-ops-claude-code.md` item #35);
- take the single-flight lock that `ait-harvest.py archive` takes (`~/.aitools/locks/harvest.lock`) before step 2 and hold it until step 3 ends; while a live holder has it, wait (the job is detached) up to 10 minutes, then skip steps 2 and 3, record them as failed steps and leave them to the catch-up;
- before step 2, check that the dotprofile is on `main`, and if it is not, skip steps 2 and 3 and record them as failed steps; in step 3, commit only the record file, then `git pull --rebase`, then push.

The next session's catch-up (`session-catchup.sh`) MUST, for every session DB in `<repo>/.aitools/sessions/` other than the starting session's, recover what is missing: the export when it is absent or older than the DB; the record when it differs from the export; the commit and the push when the record is uncommitted or the dotprofile's `main` is ahead of its upstream. The job and the catch-up MUST record each failed step, with the session id and the error, in `~/.aitools/logs/harness-db-sessionend.log`, and the next SessionStart output MUST print one line for each failed step the catch-up could not recover, in addition to the log entry. Because the date is the start date, a resumed session (`/resume`) rewrites the same record file. *Settled by this RFC (S-21, S-22).*

3.5.6. When the SessionEnd hook switches to the per-session export, it MUST stop writing the single `.aitools/channel/running-estimate.json`. That file and `.aitools/templates/mission-running-estimate.json` are retired (S-13). The implementer MUST repoint to the per-session export, or update, every reader and description of the old file: `scripts/generate-dashboard.py`, `scripts/aitools-dashboard.sh/.ps1`, `shared/hooks/dashboard-serve.sh`, the `/mission-control` and `/aitool-continue` skills, `.claude/rules/aitools-workspace.md` and `reference/artifact-harvesting.md` (D874d-61). The implementer MUST remove the tracked file and its template only after every reader is repointed, and MUST take no earlier action on the copy already published (D874d-54).

### 3.6 Store (session DB, schema 5)

3.6.1. The session DB is `<repo>/.aitools/sessions/<session id prefix>.db` (D874d-44, D874d-48), one per top-level session. The session agent and all its delegates, at every level, write to this one file.

3.6.2. At session start, `harness-db.py` MUST compare the full session id stored in an existing DB with the starting session's id. On a mismatch, two sessions share the 10-character prefix: it MUST log an error, MUST NOT write the other session's DB, and MUST use `<repo>/.aitools/sessions/<full session id>.db` instead, printing that path in its "Session DB:" line (ASM-6). Every later writer or reader that derives the path from a session id (a hook, the SessionEnd job, the catch-up) MUST apply the same rule: `<session id prefix>.db` when it holds that session id, else `<full session id>.db`. An existing DB with no `session` row is treated as the starting session's. *Settled by this RFC (S-11).*

3.6.3. All session-DB items MUST be stored in one `items` table, regardless of the type and of the agent; there is no table per agent (D874d-25, D874d-31):

```text
items   id, version, type, text, status, severity, fields, agent_id, agent_type, mission,
        source_kind, source (the item's source.location), quote, created_at
        key (id, version)
refs    from_id, from_version, to_id, kind (objective | deviation | observation |
        validated | invalidated)
```

`items` has no session-id column (D874d-31), because the file is the session. An objective's `deliverables` are kept in its `fields.deliverables` (3.2.6). The `session` table keeps the session's full id, `project_dir`, start time, `intent`, `main_effort` and `assessment`. The export adds the session id. A brief is not stored in the session DB: it is a file (3.3.2).

3.6.4. The type-specific fields (3.2.2) MUST be stored in `fields` as JSON text, parsed and validated in Python. Queries MUST NOT depend on SQLite's JSON functions: availability varies by SQLite build, and parsing in Python keeps the store independent of the build. *Settled by this RFC (S-5).*

3.6.5. Session-DB writers MUST pass the DB's path (`--db`) and their own id. There is no `--session` argument on the session-DB verbs (D874d-31, 3.6.9):

| Writer | Passes to `harness-db.py` | `agent_id` | `agent_type` (derived) | `mission` |
| --- | --- | --- | --- | --- |
| Session agent | `--db <path> --agent-id <its session id>` | its session id | `session`: the id equals the DB's session id | empty |
| Delegate, any level | `--db <path from its delegation prompt> --agent-id <its own agentId> --mission <its name>` | its agentId | `delegate`: `--mission` is given | its name |
| Hook | `--db <path> --agent-id <hook file name>` | the hook name | `hook`: the id ends in `.sh` or `.py` | empty |
| The commander, writing directly through the command channel (RFC 0002 v2) with `item add` (an agent that records the commander's words writes with its own id and `source.kind` `commander`, 3.2.1) | `--db <path> --agent-id commander` | `commander` | `commander` | empty |

`--db` and `--agent-id` are REQUIRED on every session-DB write verb. `harness-db.py` derives `agent_type` in this order: `commander` when the id is `commander`; `hook` when it ends in `.sh` or `.py`; `delegate` when `--mission` is given (a mission name, section 2); `session` when the id equals the `session_id` stored in the DB; otherwise it MUST exit 1 with an error and write nothing. There is no `--agent-type` flag. The session agent knows its session id and the DB's path from the SessionStart output ("Session started: ...", "Session DB: ..."; ASM-5); a delegate learns the DB's path from its delegation prompt (3.3.10).

3.6.6. Connections MUST use the RFC 0010 section 4 settings (WAL, `synchronous=NORMAL`, `busy_timeout=5000`, foreign keys) and `BEGIN IMMEDIATE` for writes. `ensure_schema`, which takes the write lock to run its DDL, MUST run at session start only, not on every write. A write verb that finds the DB missing or below schema 5 MUST NOT create or migrate it: the CLI MUST exit 1 with an error naming the DB's version, and a hook MUST log it and exit 0; such a session writes no items until its next start (3.6.11 applies to it). *Settled by this RFC (S-10):*

- **Agents:** when a write still fails with "database is locked" after the busy timeout, `harness-db.py` MUST retry it up to three times (four attempts in all), waiting 1, 2 and 4 seconds before the retries, and then MUST exit 1 with the error. The agent MUST then record the failed write as a deviation with cause `blocker`, in its AAR (a delegate) or its reply (the session agent), and MUST write that deviation to the DB once a later write succeeds.
- **Hooks:** a hook MUST NOT retry a failed write; it MUST log the failure and exit 0 (RFC 0010 section 8).

3.6.7. The migration from schema 4 MUST be forward-only (no step returns a DB to schema 4) and MUST run inside `ensure_schema` (RFC 0010 section 5). The implementer MUST test it on copies of the live session DBs before it ships, as PR #181 was tested. *Settled by this RFC (S-12, S-17).* It maps:

| v4 | v5 |
| --- | --- |
| `observations` rows | `items` rows, `version` 1; `observation_id` becomes the id `<TYPE>-<n>`, numbered per type in `observation_id` order (the old number in `fields.legacy_id`); `category` becomes `type`; `text`, `status`, `severity`, `source_kind`, `source`, `quote` and `created_at` keep their columns; `status` `pending` becomes `unverified` for an assumption and `NULL` for the other types; the `refs` column becomes rows of the `refs` table, each with `kind` `observation` |
| `observations.evidence`, `confidence`, `criteria`, `cause`, `effect`, `suggestion`, `legacy_category` | `fields` (JSON), keyed by the column name |
| `attributed_to` | `agent_id`, unchanged; `NULL` (rows that came from v3) becomes `unknown`. `agent_type` follows the value: `commander` for `commander`; `hook` for a hook's file name (`*.sh`, `*.py`); `delegate` for a mission name (`<mission name>`, or an older `S<n>-...` name); otherwise `session` |
| type `finding` | `observation`, `fields.legacy_category` `finding`. A v4 finding records what was seen and analyzed, not what was acted on, so it is an observation (D874d-20), although the glossary's `replacedBy` for the retired term is `deviation` (D874d-28) |
| type `fact` | `fact` (D874d-43) |
| `decisions` rows | items of type `decision`: `decision_id` becomes `id` (its record id, 3.2.4), `title` becomes `text`, `decided_at` becomes `created_at`, `status` keeps its column, and `fields` holds `description`, `implementation_evidence` and `implemented_at` |
| `deviations` rows | items of type `deviation`, id `DEV-<n>` in `deviation_id` order (the old number in `fields.legacy_id`), `from.kind` `plan`, `text` from the description, `effect` from the impact, `fields.batch_origin` from `batch_origin` |
| `session` | unchanged; `schwerpunkt` holds `main_effort`; the columns `intent` and `assessment` are added |
| `messages` (SITREP, SPOTREP) | unchanged: messages are not items |
| `missions`, `delegation_log`, `commander_directives`, `commander_feedback`, `events`, `completed_work`, `hard_requirements`, `version_history` | unchanged (RFC 0010: never remove columns) |
| `schema_version` | a row for version 5 is added when the migration completes |

After the migration, views named `observations`, `decisions` and `deviations` over `items` MUST present the v4 column names, latest versions only, for existing readers such as `intelligence-stop.py`. Each view column is an `items` column under its v4 name (for `decisions`: `id AS decision_id`, `text AS title`, `created_at AS decided_at`; for `observations`: `type AS category`); a v4 column that v5 keeps in `fields` is presented as `NULL`, because the views, like every query, do not use SQLite's JSON functions (3.6.4). The views MUST NOT accept writes, and the migration MUST NOT create an index on a view. A migrated row (one with `fields.legacy_id` or `fields.legacy_category`) is exempt from the type-specific fields that 3.2.2 requires, in `validate` and in the DB's checks.

3.6.8. `scripts/harness-db.py` is the schema's source of truth, and `reference/harness-db-schema.sql` is generated from it (PR #181). This supersedes RFC 0010 section 5, which called the `.sql` file canonical, and RFC 0010 section 7, which called the export git-tracked (D874d-52).

3.6.9. `--session` is removed from every session-DB verb that 3.6.10 lists, write or read, and replaced by `--db` (D874d-31). The harness-DB verbs (`knowledge`, `edge`, `nogood`) and the lifecycle verbs (`session start | end`, `process-events`, `mission`) keep their `--session`: there it names a session in the cross-session harness DB, or finds `.scratch/session-<session id>/`, which needs the full session id that the 10-character DB name does not give. The removal MUST ship in the same change as the hooks' switch to `--db`, and `aitools` MUST deploy the helper and the hooks together (3.6.12). There MUST NOT be a deprecated `--session` alias (D874d-57). *Settled by this RFC (S-15).*

3.6.10. Every session-DB verb takes `--db`: the read verbs `ol list`, `decision list`, `incident list` and `search`; `log` and `directive add | list | poll | ack`, which keep their stores (`messages`, `commander_directives`); and the verbs this RFC adds or changes:

- `item add | update | list` (new);
- `observation add` and `ol add`, which write items of their type;
- `decision add`, which writes a `decision` item;
- `incident add`, which writes a `deviation` item (a process deviation, `from.kind` `plan`; not the `observation` of an `INCIDENT:` marker, 3.4.5);
- `estimate set` (new, 3.5.3);
- `aar --db <path> --agent-id <id> --brief <path>` (new), which renders the rows with that `agent_id` as the delegate's AAR, taking `provenance.mission` from the brief's file name, `provenance.brief` from `--brief`, and each objective's number and verbatim text from the brief, and each objective's status, `how` and deliverables from the delegate's objective rows;
- `export --format json` (existing), which now writes the per-session export (3.5.5).

`knowledge add` keeps its store, the cross-session harness DB, and its `--session`. The `validate` verb, which takes a file and no `--db`, is described in 3.7.2.

3.6.11. Until schema 5 ships (section 2), agents MUST NOT write the items of the AAR and the running estimate to the DB. A delegation prompt then gives no DB path, and the AAR hand-back is the whole record (AMB-6 of the issue).

3.6.12. **Version skew.** A schema-4 `harness-db.py` crashes on a schema-5 DB: its `migrate_v4` runs before its version check, and it tries to drop and index the `observations` view. Therefore:

- the v5 helper MUST check the DB's schema version before it migrates, and MUST leave a newer DB untouched (hooks exit 0, CLI exits 1);
- the migration to v5 MUST run only through the deployed helper, after `aitools` has deployed the v5 helper and hooks together;
- a repo or worktree copy of `harness-db.py` MUST NOT open a session DB under any `<repo>/.aitools/sessions/` directory: the hooks MUST resolve only `~/.aitools/bin/harness-db.py`, without their fallbacks to `<repo>/scripts/harness-db.py` and `~/repos/aitools/scripts/harness-db.py` (a hook that finds no deployed helper exits 0, section 6), and tests and probes MUST use throwaway DBs outside that directory;
- the deploy MUST report a skipped helper or hook (an `[s]kip` at the review menu) as a WARN, because the helper and the hooks that call it (`harness-db-sessionstart.sh`, `harness-db-sessionend.sh`, `scratch-init.sh`, `command-channel-stop.sh`, `intelligence-stop.py`) are safe only at the same version;
- the harness DB (`.aitools/harness.db`) shares `SCHEMA_VERSION`: the v5 helper records version 5 in it although its tables do not change, and a v4 helper then warns on it and changes nothing (`record_schema_version`).

*Settled by this RFC (S-20).*

### 3.7 Schemas, templates and validation

3.7.1. Each document kind MUST have a schema, written as a JSON Schema file that names its draft in `$schema`, and a template, an empty instance:

| Kind | Files |
| --- | --- |
| Schemas | `reference/schemas/mission-brief.schema.json`, `reference/schemas/aar.schema.json`, `reference/schemas/running-estimate.schema.json` |
| Templates (empty instances) | `reference/templates/mission-brief.json`, `reference/templates/aar.json`, `reference/templates/running-estimate.json` |
| Prose reference | `reference/structured-reports.md` |

The brief's template holds one objective with an empty text (`{"objectives": [{"number": 1, "text": ""}]}`) and no other node, since `objectives` is the only required node (3.3.3); it validates once that text is filled (3.7.2). `deploy-harness` copies the git-tracked `reference/` tree to `~/.aitools/reference/` read-only, so an agent in any repo can read the schemas. *Settled by this RFC (S-1).*

3.7.2. Validation MUST use the Python standard library only (RFC 0010 section 2). *Settled by this RFC (S-6).* `harness-db.py validate --kind brief | aar | estimate <file>` MUST perform the checks below for the kind given, MUST exit 0 when all pass, and MUST exit 1 when any fails, printing one line per violation (`<JSON path>: <rule>`) to stderr:

- **the JSON Schema subset the schema files use:** `type` (a type name), `required`, `properties`, `items`, `enum`, `minItems`, `additionalProperties: false`, and `$ref` to `#/$defs/<name>` in the same file. The AAR and running-estimate schema files hold the shared item and entry definitions (3.2) in their own `$defs`, identical in the two files, and a test compares them; the brief's schema file defines its own entries (3.3.4);
- **for a brief, the rules JSON Schema cannot express:**
  - `objectives` is present and holds one or more entries (3.3.3);
  - an RFI's `number` matches `R<sid4>-<n>`; a decision's `number` matches `D<sid4>-<n>` or is the id of the decision's own record; the number of any other entry is a positive integer; no number repeats within its node (3.3.5);
  - every `text`, `question` and `answer` is a non-empty string (3.3.4);
- **for an AAR and an export, the rules JSON Schema cannot express:**
  - a `quote` is present when `source.kind` is `commander`;
  - an objective whose `status` is `partly` or `not accomplished` cites at least one deviation in `deviation_refs`;
  - ids match `<TYPE>-<n>`, `R<sid4>-<n>`, `R<mission name>-<n>` or `D<sid4>-<n>`; a decision that keeps the id of its record (3.2.2), such as `D-DEL6`, is exempt from this check;
  - timestamps are UTC in the form `YYYY-MM-DDTHH:MM:SSZ`, optionally with a fraction of 1 to 6 digits after the seconds;
  - item nodes hold items, and plain nodes hold plain entries (3.2.1a);
  - every deliverable entry's `kind` is one of its values (3.2.6).

The implementer MUST NOT add a third-party validator. For an AAR, `validate` reads the last fenced JSON block of a hand-back (3.4.1).

### 3.8 Names and ids

| Kind | Convention | Example |
| --- | --- | --- |
| Mission brief (default) | `<session scratch dir>/<mission name>-brief.json` | `874d-3-spec-verify-brief.json` |
| Mission brief (long lifecycle, on the commander's order) | `<repo>/briefs/<mission name>-brief.json`, tracked | `briefs/0036-1-brief-skill-brief.json` (illustrative) |
| Brief entry number | an RFI `R<sid4>-<n>`; a decision `D<sid4>-<n>` or its record id; any other entry a positive integer (3.3.5) | `R0036-25`, `D874d-49`, `1` |
| AAR file (on request only) | `<session scratch dir>/<mission name>-aar.json` | `874d-3-spec-verify-aar.json` |
| Session DB | `<repo>/.aitools/sessions/<session id prefix>.db` | `dbd05b0c-2.db` |
| Export (project repo, untracked) | `<repo>/.aitools/channel/estimates/<session id prefix>.json` | `dbd05b0c-2.json` |
| Record (dotprofile, tracked) | `<dotprofile>/running-estimates/<project>/<YYYY-MM-DD>_<session id prefix>.json` (session start date, UTC) | `running-estimates/aitools/2026-11-15_dbd05b0c-2.json` |
| Session RFI | `R<sid4>-<n>`; a delegate's provisional RFI `R<mission name>-<n>` | `R874d-28` |
| Decision | `D<sid4>-<n>` | `D874d-53` |
| Specified task | `ST<sid4>-<n>`, where `<sid4>` comes from the session in which it was created (section 2; D0036-3) | `ST874d-3` |
| Batch of a specified task | `<specified task id>.<m>`, where `<m>` is a number from 0 up, with a letter appended to a batch inserted between two others or split into parts | `ST874d-3.4b`, `ST874d-4.2a` |

The directories and files the harness creates MUST NOT have spaces in their names (D874d-53). The roots it is given, `<repo>` and the dotprofile path, can contain spaces, so every script MUST quote them where it expands them. *Settled by this RFC (S-22).*

### 3.9 Delegation duties

3.9.1. These delegation duties carry the documents. They are recorded as decisions in `shared/rules/delegation.md` and as practice in `/delegate` (D-DEL7):

| Decision | Duty | By |
| --- | --- | --- |
| D-DEL8 | Mission objectives verbatim in the delegation prompt, recursively through the chain of command (D874d-13) | commander |
| D-DEL9 | A blocker is reported at once, with a recommended course of action; this is a standing duty (D874d-16, D874d-26) | commander |
| D-DEL10 | A brief for every delegate; the prompt gives its path and says to read it in full (D874d-27) | commander |
| D-DEL11 | The final report, the hand-back, is the AAR (D874d-29) | commander |
| D-DEL12 | Unstructured content goes in the prompt body, not the brief (D874d-32) | commander |
| D-DEL13 | Every delegate loads `/delegate` at start | the session agent dbd05b0c, review after (D-DEL5); the commander placed the standing duties in the skill (D874d-64) |

3.9.2. **Deployment lag.** D-DEL8 to D-DEL13 reach a delegate only once `aitools` deploys the updated `/delegate` and rule, and the deployed copy can lag the source. Until then, the delegating agent MUST restate in the delegation prompt each of D-DEL8 to D-DEL13 that the deployed `/delegate` does not yet carry. The brief MUST NOT carry them (D874d-64), and the prompt MUST still carry the prompt elements `/delegate` lists.

3.9.3. The delegation guards (`delegation-duty-guard.sh`, `workflow-delegation-guard.sh`) MUST check that a delegation prompt contains an absolute path ending in `-brief.json` and the words "read your mission brief in full" (case-insensitive), the instruction of 3.3.10 (D874d-27), in observe mode first (`.claude/rules/hook-rollout.md`). They score `/delegate` elements 2 (rules and CLAUDE.md files) and 4 (operational learning) from the prompt, since the brief no longer holds files or operational learning (D0036-11).

3.9.4. At v2.0 of this RFC, `shared/rules/delegation.md` (D-DEL10) and `shared/skills/delegate/SKILL.md`, on `main` since commit 311ad1ff, name the brief `<sid4>_<mission name>-brief.md` in Markdown and do not say that the hand-back is JSON, and neither points to `/brief`. The implementation brings them in line with this RFC (D874d-49; section 8).

---

## 4. Settled by this RFC

Each point below is decided here, not by the commander, and is listed under "Review after" for the commander's review (D-DEL5). The commander has since decided some of them: S-18 (accepted, D874d-55; its brief part superseded by D0036-11), S-19 (accepted, D874d-56), S-8 (replaced by `artifacts[]`, D874d-65, then removed with them, D0036-11) and S-26 (its brief part replaced, D0036-12).

| ID | Point | Settled as | Why |
| --- | --- | --- | --- |
| S-1 | Where the schemas and templates live (issue AMB-2) | `reference/schemas/`, `reference/templates/`, `reference/structured-reports.md` (3.7.1) | `deploy-harness` already copies `reference/` to every machine, read-only |
| S-2 | Who updates the running estimate, and where it is kept (issue AMB-3) | The session agent, at each prompt turn and after each hand-back, once schema 5 ships; `intent`, `main_effort` and `assessment` in the `session` table (3.5.3) | The prompt-turn checklist already runs every turn; these three are not items |
| S-3 | Briefs for workflow delegates (issue AMB-5) | One brief per `agent()` call (3.3.10) | The delegation rule covers workflows; a workflow delegate cannot ask for what it was not given |
| S-4 | Changing an item (issue AMB-7) | Append a new version, key (`id`, `version`); readers take the latest (3.2.5) | Provenance is never deleted |
| S-5 | Type-specific fields (issue AMB-8) | One `fields` column of JSON text, parsed in Python (3.6.4) | Keeps the store independent of the SQLite build |
| S-6 | Validating documents (issue ASM-7) | A stdlib validator: the JSON Schema subset plus coded rules (3.7.2) | RFC 0010 section 2: stdlib only; JSON Schema cannot express all of the requirements |
| S-7 | Item ids in documents | Numbered from 1, or the copied record's ids; an AAR's objectives and the brief's assumptions keep the brief's numbers, as `OBJ-<number>` and `ASM-<number>` (3.2.4, 3.4.4) | Traceability to the issue's ASM and AMB ids and to the brief |
| S-8 | Where a brief lists the mission's references | *Superseded by D874d-65* (`artifacts[]`), *then by D0036-11* (no `artifacts` node): the files a delegate reads are named in its delegation prompt (3.3.10) | The commander's decisions |
| S-9 | Delegates confined to their worktree (ASM-3, ASM-4) | The brief goes in the delegating agent's own scratch and the AAR names it; the delegating agent records the delegate's missing items (3.3.10, 3.4.8) | `/delegate`: worktree isolation "confines writes to the worktree" |
| S-10 | Lock contention (ASM-2) | `harness-db.py` retries a locked write three times for an agent, then exits 1, and the agent records a blocker; hooks never retry; `ensure_schema` runs at session start only (3.6.6) | A locked DB fails loudly without stalling a hook |
| S-11 | Prefix collision (ASM-6) | Checked at session start; the colliding session uses its full id as the DB name (3.6.2) | No session is left without a DB |
| S-12 | Existing tables, verbs and readers | Views `observations`, `decisions` and `deviations` with v4 columns; each verb keeps or changes its store as 3.6.10 says (3.6.7) | Existing readers such as `intelligence-stop.py` keep working |
| S-13 | The old single export | Retired, with every reader repointed or updated (3.5.6) | Replaced by the per-session export and the dotprofile record |
| S-14 | Briefs, AARs and copies of the commander's words reaching a tracked path | The harvester treats `*-brief.json` and `*-aar.json` as ephemeral (it already treats `*.tmp` so), and agents save copies of transcripts, prompts and issue bodies as `*.tmp` (section 7) | The harvester copies every other top-level scratch file into the tracked `harvesting/` of a public repo |
| S-15 | Removing `--session` | From the session-DB verbs that 3.6.10 lists, write and read, in the same change as the hooks; helper and hooks deploy together (3.6.9) | Elsewhere `--session` names a session in the cross-session DB |
| S-16 | Key order | Writers emit the spec's order; readers do not depend on it (3.1.5) | JSON objects are unordered |
| S-17 | The v4 to v5 mapping | The table in 3.6.7, every column and table accounted for | No v4 data is lost |
| S-18 | Writer fields of items inside a document | Inherited from `provenance` in an AAR; required on every DB row (3.2.1). A brief has neither items nor `provenance` (D0036-11, D0036-12) | A document has one writer and one time. Accepted by the commander (D874d-55) |
| S-19 | A superseded decision | Status `superseded` and `superseded_by[]` (3.2.2) | The issue keeps superseded decisions as the record. Accepted by the commander (D874d-56) |
| S-20 | Version skew between helper, hooks and DB | Version check first; migration only through the deployed v5 pair; a skipped deploy is a WARN (3.6.12) | A v4 helper crashes on a v5 DB (observed on a throwaway DB) |
| S-21 | The SessionEnd sequence | One detached job: export, copy, commit, push, with a lock and a rebase; catch-up recovers each step (3.5.5) | Two separate hooks have no order, and the SessionEnd window is 1.5 seconds |
| S-22 | `<repo>`, `<project>`, the record's date, spaces in paths | The recorded project root, the base name of its main worktree, the session's start date; no spaces in names the harness creates (section 2, 3.5.5, 3.8) | The working directory changes; the start date fits D874d-53's example |
| S-23 | Document ids against DB ids | The DB assigns new ids, keeps `fields.doc_id` and rewrites refs; a delegate's RFIs in a document not yet in the DB are `R<mission name>-<n>` (3.2.4) | Parallel documents would collide |
| S-24 | Credentials in verbatim quotes | Replaced by `[redacted]`, the one permitted change (3.2.1, 3.3.6) | The verbatim rule and the no-secrets rule otherwise conflict |
| S-25 | What a session is | One Claude Code session, identified by its session id; `/clear` starts a new session, `/resume` continues it (section 2) | SessionEnd fires on both |
| S-26 | The structure of a deliverable entry | `{kind, ref, text}` in an objective's `deliverables[]` of an AAR or a running estimate (3.2.6). Its brief part (`{kind, ref, objective, text}`, exactly one `aar`) is replaced by the brief's `{number, text}` (D0036-12); a delegate hands back its AAR whatever its brief lists | One shape for what an objective produced; a delegating agent checks each `ref` it receives |
| S-27 | Specified task ids in the documents and the store, and batch ids | An `ST<sid4>-<n>` id is not an item id: no document node lists specified tasks, and the DB assigns no ST ids; a plan names them in text. A batch is `<specified task id>.<m>` (3.2.4, 3.8) | The commander fixed the specified task's id (D0036-3); the batches needed ids that carry their specified task's id |
| S-28 | An optional brief node with nothing in it | It MAY be absent or `[]` (3.3.3) | D0036-11 makes the node optional and says nothing about how an empty one is written; both forms validate |
| S-29 | The numbers of brief entries, and the brief's name | An RFI keeps its session RFI id and a decision its decision id; other entries are integers from 1 within their node; numbers are never reused. The session agent names the brief's mission and tells the commander (3.3.2, 3.3.5) | The RFIs and decisions of a `/brief` session already have ids in the session's record (D874d-41); one id per RFI or decision keeps the brief, the transcript and the plan in step |
| S-30 | Verbatim text and citations in a brief | The commander's words verbatim in objectives, RFI answers and decisions he stated; no line numbers into editable files, but ids, paths, headings, SHAs and transcript lines are allowed (3.3.6) | D-DEL8 and D874d-13 keep the commander's words verbatim; D0036-5 rules out plan line numbers, which go stale with every edit |
| S-31 | How a `/brief` session is run, besides D0036-13 | Read the sources first; each question a session RFI with context and a suggested answer; answers recorded verbatim; read-back of what they settle; the file written after each answer; the session ends on the commander's confirmation with every RFI answered; no plan in the session (3.3.7) | The prompt-turn checklist (items 4.6 and 5) and the confirmation brief of mission command already govern questions to the commander and the read-back of what he decides; a brief written only at the end would be lost to a compaction |
| S-32 | The brief rule, and `/brief` against `/delegate` | A user-scope rule `shared/rules/brief.md` with the governing principle and the trigger directive; the skill at `shared/skills/brief/SKILL.md`; `/delegate` points to `/brief` (3.3.8) | Rules hold the trigger, skills the practice (`reference/rules.md`, `reference/skills.md`); `/brief` serves any repo |
| S-33 | How a plan uses a brief | The plan names the brief, cites its entries by node and number, covers every objective and deliverable, and sends what the brief does not settle back to the commander as an RFI (3.3.9) | D0036-5 and D0036-7: the plan is made from the brief, never the brief from the plan |
| S-34 | Briefs for delegates | The delegating agent writes each delegate's brief in the brief schema, from its own brief and plan, without a `/brief` session; the files to read, the session DB path and an AAR file request move to the delegation prompt (3.3.10) | D-DEL10 (D874d-27) still requires a brief for every delegate, and the commander is not present below the session agent |

---

## 5. Alternatives considered

| Alternative | Outcome |
| --- | --- |
| One JSON file per session as the store | Rejected: one JSON file cannot take parallel writers safely (R874d-1); SQLite is the store (D874d-35) |
| A table per agent | Rejected: tables would multiply with every delegate and queries would need unions; one table with `agent_id` (D874d-25, D874d-31) |
| A Markdown brief named `<sid4>_<mission name>-brief.md` | Replaced by `<mission name>-brief.json` (D874d-42) |
| An AAR file by default | Rejected: the AAR is the hand-back; a file only on request (D874d-47) |
| `harness-db.py mission` commands that keep a `missions` table | Rejected: each delegate finds its own agentId (D874d-33); the brief file and the delegate's rows carry the rest |
| A `finding` type | Retired: what was acted on is a deviation, what was seen is an observation (D874d-22, D874d-28) |
| A list of conditions to report at once in each brief | Rejected: reporting a blocker at once is a standing duty (D874d-26) |
| A third-party JSON Schema validator | Rejected: stdlib only (RFC 0010 section 2) |
| Committing the export in the project repo | Rejected: the export stays untracked and the record goes to the dotprofile (D874d-52) |
| A deprecated `--session` alias for one release | Rejected by the commander (D874d-57); skew is handled by S-20 |
| `rules[]` and `skills[]` in the brief (S-8: `rules[]` entries `{path, kind}`) | Replaced by `artifacts[]` (D874d-65), itself removed (D0036-11) |
| Separate `rules[]` and `references[]` lists, binding and not | Rejected: `artifacts[]` said how to read each file (D-DEL6); `artifacts[]` is removed in turn (D0036-11) |
| `ambiguities`, `access`, `name_prefix`, `duties` and `return {hand_back, file}` in the brief | Removed by the commander (D874d-70); their content moves to RFIs, decisions, constraints, the prompt and `deliverables` (3.1.3) |
| The ten-node brief of v1.x (`provenance`, `identity`, `intent`, `objectives`, `constraints`, `assumptions`, `decisions`, `operational_learning`, `artifacts`, `deliverables`), its entries items with `id`, `type`, `source` and `quote` | Replaced by six nodes of `{number, text}` entries, an RFI `{number, question, answer}`, only `objectives` required (D0036-11, D0036-12) |
| Six nodes with `artifacts` and without `rfis`, `objectives` and `deliverables` required (D0036-9) | Superseded by D0036-11 and D0036-12 |
| A brief written by the delegating agent from an existing plan, citing it by line number | Rejected by the commander: the brief comes before the plan and is prepared with him (D0036-5, D0036-7, D0036-8) |

---

## 6. Cross-platform

- **`harness-db.py`:** standard library only. Its header requires Python 3.10 or later. RFC 0010 section 11 gives 3.8; the floor stated in the code, 3.10, applies. Hooks find Python as `python3`, then `python` (RFC 0010 section 6).
- **Hooks:** bash on every platform (`.claude/rules/cross-platform.md`, "Hook portability"). A hook MUST exit 0 when Python or the DB is missing (RFC 0010 section 8).
- **Paths:** the harness creates no names with spaces, and every script quotes the roots it is given (3.8).
- **The detached SessionEnd job** uses the same detachment as `session-archive.sh`. The implementer MUST verify on Windows that it outlives Claude Code there, and MUST NOT assume it.
- **Finding a delegate's agentId:** verified for Claude Code only (D874d-33). In Claude Code web, delegates cannot delegate further (nesting depth 1), but briefs and AARs still apply. Cursor harnesses are not yet examined (section 8).
- **`/brief` and the brief rule** are a skill and a rule in `shared/`, deployed to Claude Code and Cursor on every platform like every other harness skill and rule; a `/brief` session needs no script.

---

## 7. Security and privacy

- **The aitools repo is public** (`gh repo view`: visibility PUBLIC). Briefs, AARs, running estimates and copies of transcripts, prompts and issue bodies carry the commander's words verbatim and the session's content; a brief made in a `/brief` session carries his answers to every RFI verbatim. An agent MUST NOT commit them to a project repo, with one exception: a brief the commander orders into the briefs directory (3.3.2, 3.3.2a; D874d-72 to D874d-74).
- **The project-repo export stays untracked; the record goes to the commander's dotprofile** (D874d-52). The dotprofile already receives the full session transcripts (`ait-harvest.py archive`), so the record adds no new kind of exposure there.
- **Existing exposure.** At v2.0 of this RFC, the single export `.aitools/channel/running-estimate.json` is tracked: last committed in `5d8fa521` (2026-11-15), holding one observation. `harvesting/` holds tracked files whose names show session content, among them prompts, AARs, briefs and issue bodies. The commander decided that this work takes no action on them (D874d-54). The old export stops being written when the SessionEnd hook switches to the per-session export, and is removed once every reader is repointed (3.5.6). A history rewrite is destructive, and an agent MUST NOT rewrite history without the commander's order. The brief deleted on 2026-11-27 (D0036-10) remains in the repository's history.
- **Harvester (S-14).** The SessionEnd and SessionStart harvester copies every non-ephemeral top-level file of a session's scratch directory into the tracked `harvesting/`. Among `.json` files it exempts only `package-lock*`, `node_modules*`, `tsconfig*` and `*.config.json` (`ait-harvest.py` `_is_ephemeral`).
  - It MUST treat `*-brief.json` and `*-aar.json` as ephemeral (`_is_ephemeral` already treats `*.tmp` so).
  - An agent that saves a copy of a transcript, a prompt or an issue body in a scratch directory MUST give it a name ending in `.tmp`.
  - Until the harvester change above ships, an agent MUST NOT commit a harvested copy of a brief, an AAR, a transcript, a prompt or an issue body.
- **Other repos.** The SessionStart hook creates `.aitools/` and `.scratch/` in any repo a session runs in, and outside aitools nothing ignores them. At session start, in any git repo where `git check-ignore` reports `.aitools/` or `.scratch/` as not ignored, the SessionStart hook MUST append each such entry to the file that `git rev-parse --git-path info/exclude` names (that file is local and never committed; in a linked worktree `.git` is a file, not a directory, which is why the hook asks git for the path), and MUST report each entry in the session that appends it; an entry already appended is not reported again (D874d-58).
- **No credentials.** Writers MUST NOT copy credentials or access tokens into any item or brief entry; in a quote or a brief, the writer MUST replace each with `[redacted]` (3.2.1, 3.3.6, S-24).

---

## 8. Implementation

The plan of v1.x and the implementing mission's brief were deleted on the commander's order (D0036-10: "let's delete the brief and the plan that go along with it."). A new plan is produced from a brief, as 3.3.9 specifies. The work this RFC requires, in no order (the plan sets the order):

| Work | What |
| --- | --- |
| The `/brief` skill and the brief rule | `shared/skills/brief/SKILL.md` (3.3.7), `shared/rules/brief.md` (3.3.8), and `/delegate` pointing to `/brief` |
| Reference, schemas, templates, validation | The three schemas and templates, the `validate` verb and its tests, `reference/structured-reports.md` (3.7) |
| The harness text | `shared/rules/delegation.md` and `/delegate` (3.3.10, 3.4, 3.9), the glossary (`mission brief`, `after action review`, `artifact`, `session RFI`), the prompt-turn checklist (R and D ids, item 12: 3.5.3), `reference/framework-intelligence-types.md`, `ROADMAP.md`, `.claude/rules/aitools-workspace.md` and `rfcs/0010-python-sqlite-engineering.md` (D874d-49, D874d-61) |
| Session DB, schema 5 | Migration, views, version skew, the CLI and the hooks' switch to `--db` (3.6) |
| Hooks, the SessionEnd job, the harvester | The delegation guards (3.9.3), an AAR check, the SessionEnd job and catch-up (3.5.5), the harvester exclusion (section 7) |
| Readers | The skills and dashboards that read the documents; the old export retired (3.5.6) |
| Release | Release notes, the roadmap row, the glossary check, and the doctrine adoption through `/frameworks` |

The implementing mission launches only on the commander's order (D874d-45, D0036-1). The status table of its plan is updated inside each specified task's PR (D874d-60).

**Out of scope:**

- the `/debrief` and `/channel` skills (D874d-11; `/brief` is specified here, D0036-4);
- sharing estimates across sessions, and distributed sessions (D874d-9, D874d-10);
- harnesses other than Claude Code, beyond recording what is found when they are examined (D874d-33).

---

## 9. Open questions

Open with the commander (session 86d6da03), each raised as a session RFI with a suggested answer:

- **R0036-25:** whether "RFCs" in D0036-11 and D0036-12 means RFIs. This RFC reads it as RFIs, the `rfis` node: each entry has "question and answer", and the commander wrote "rfc" for an RFI before (L95: "rfc 1) no", answering R0036-1).
- **R0036-26:** whether the numbers of 3.3.5 (S-29) are right: session ids for RFIs and decisions, integers for the other entries.
- **R0036-27:** whether a delegate still receives a brief (D-DEL10), written by its delegating agent without a `/brief` session (3.3.10, S-34).
- **R0036-28:** whether `/brief` amends D-DEL7, so that `/delegate` stays the single body of delegation practice and points to `/brief` for briefs (3.3.8, S-32).
- **R0036-29:** how the implementation starts, since `/brief` does not exist yet: build the skill and the rule first, then prepare the brief for the rest of the work in a `/brief` session.
- **R0036-30:** whether the brief rule's trigger (3.3.8) is right: `/brief` before any plan for work the commander orders.

Answered: R874d-29 to R874d-33 on L3394 (D874d-54 to D874d-58), R874d-40 to R874d-43 on L3479 (D874d-66 to D874d-69), R874d-44 and R874d-45 on L4045 (D874d-71 to D874d-74), and R874d-46 to R874d-48 on L4523 (D874d-75 to D874d-77); in session 86d6da03, R0036-1 on L95 (D0036-2), and R0036-3 to R0036-6, on the name that replaces the work package, on L243, L249, L288 and L518 (D0036-3). R0036-7 and R0036-8, open at v1.6, and every other RFI of session 86d6da03 up to R0036-23 were withdrawn on the commander's order (L1669: "erase all open RFIs"). The other points of section 4 remain subject to the commander's review (D-DEL5). The implementer MUST raise each point it finds unclear with the commander as a session RFI with a suggested answer.

---

## 10. References

- **Issue** nobul-tech/aitools#180, body v5.6: decisions D874d-1 to D874d-77 (section 1), naming (section 2), schema (section 3), store (section 4), implementation (section 7). Comments: the commander's answers (2026-11-15), the March history, "Doctrine behind the design", "Answers recorded", "Sections 5 and 6 (moved in v5.4)" (the standards and specs, and the assumptions and ambiguities), "Body version history (moved in v5.5)" and "Commander's decisions on the analysis type and the AAR node (2026-11-15)".
- **Session 86d6da03:** its transcript, `~/.claude/projects/-Users-new-jose-repos-aitools/86d6da03-bd3d-4a3b-9b47-bf0297936036.jsonl` (macOS); the commander's prompts on L95, L243, L249, L288, L518, L1477, L1491, L1649, L1669, L1731 and L1765 (D0036-1 to D0036-13).
- **RFCs:** 0005-v2 (session intelligence), 0006 (delegation, P1 briefing-first), 0010 (Python and SQLite engineering).
- **Harness:** `shared/rules/delegation.md`, `shared/skills/delegate/SKILL.md`, `reference/framework-intelligence-types.md`, the glossary (`/glossary`), `reference/prompt-turn-checklist.md`, `reference/tool-ops-claude-code.md` (item #35), `reference/rules.md`, `reference/skills.md`.
- **Code:** `scripts/harness-db.py`, `scripts/ait-harvest.py`, `scripts/generate-dashboard.py`, `shared/hooks/harness-db-sessionstart.sh`, `harness-db-sessionend.sh`, `session-archive.sh`, `session-catchup.sh`, `intelligence-stop.py`, `dashboard-serve.sh`, `delegation-duty-guard.sh`, `workflow-delegation-guard.sh`.
- **Verifiers' reports** (session dbd05b0c, 2026-11-16), as AAR files in the session scratch directory (untracked, on the machine that ran the session, S-14): `874d-3-spec-verify-aar.json`, `874d-4-adversarial-aar.json`, `874d-5-brief-verify-aar.json`, `874d-6-standards-verify-aar.json`; the language reviewers' `874d-7-normative-language-aar.json`, `874d-9-implementer-read-aar.json` and `874d-11-consistency-aar.json`; and `874d-10-consistency-forensics-aar.json`, on why mission 874d-8 stopped.
- **Doctrine:** TC 7-0.1 (2025), ADP 5-0 (2019), FM 5-0 (04 November 2024: mission analysis, 5-27, 5-66, 5-67 and Figure 5-4; read by session 86d6da03), ADP 6-0 (2026), FM 6-99 (2021), AR 11-33 (2022), FM 1-02.1 (30 May 2026: `specified task`, `task`, and `confirmation brief`; read by session 86d6da03 and mission S2-Prov, quoted in `reference/framework-mission-command.md` v1.1); report of mission 874d-1-aar-doctrine (`.aitools/channel/handoffs/2026-11-15_dbd05b0c-missions/874d-1-aar-doctrine/874d-1-aar-doctrine-report.md`, untracked at v1.4).

---

## Appendix A. Where each decision is carried

The first table lists every decision of issue #180 section 1 (D874d-1 to D874d-77); the second, the decisions the commander made in session 86d6da03 (D0036-1 to D0036-13). A note writes "-22" for D874d-22. "Superseded" means a newer decision replaced it, in whole or in part. "Session only" means it governed the session's own work, not the implementation.

| Decision | Carried in | Note |
| --- | --- | --- |
| D874d-1 | 3.2.2 proposal (barrier analysis) | Node set superseded by -19, -22, -29 |
| D874d-2 | 3.1.3 | Superseded by -22 (no `findings` node) |
| D874d-3 | 3.1.3, 3.2.2 | Superseded by -22 and -28 |
| D874d-4 | 3.1.2 | Superseded by -29 (`operational_learning` is its own node) |
| D874d-5 | 3.4.5 | |
| D874d-6 | 3.6.7 (`messages`: SPOTREP) | |
| D874d-7 | 3.7.1 | Format superseded by -35 (store) and -42 (files) |
| D874d-8 | 3.5.1 | "as json" superseded by -35 |
| D874d-9 | 3.5.1, section 8 | |
| D874d-10 | section 8 (out of scope) | |
| D874d-11 | section 8 (out of scope) | Superseded in part, for `/brief`, by D0036-4 |
| D874d-12 | 3.3.1 | |
| D874d-13 | 3.2.2, 3.3.6, 3.3.10, 3.4.4, 3.9.1 | |
| D874d-14 | 3.2.2, 3.4.2 | |
| D874d-15 | 3.2.2, 3.4.2 | |
| D874d-16 | 3.9.1 | The prompt's list superseded by -26 |
| D874d-17 | section 2, 3.2.2 | |
| D874d-18 | section 2 | |
| D874d-19 | 3.1.3, 3.1.4 | |
| D874d-20 | 3.2.2, 3.6.7 | |
| D874d-21 | 3.2.3 | |
| D874d-22 | 3.1.3, 3.2.2 | |
| D874d-23 | 3.2.2, 3.4.4 | |
| D874d-24 | 3.2.2 | |
| D874d-25 | 3.2.1, 3.6.3 | |
| D874d-26 | 3.1.3, 3.3.10, 3.9.1 | |
| D874d-27 | 3.3.10, 3.9.1, 3.9.3 | "The mission brief is as we have spec'ed so far" superseded by D0036-11 and D0036-12; the brief's path and the instruction to read it in full stand |
| D874d-28 | 3.2.1, 3.6.7 | |
| D874d-29 | 3.1.4, 3.2.2, 3.2.3, 3.4.5, 3.9.1 | `provenance` stands for the AAR and the estimate; a brief has none (D0036-11) |
| D874d-30 | 3.2.2 (`deliverables`; no `artifact_refs`) | Its glossary requirement is set aside at present (D874d-66) |
| D874d-31 | 3.6.3, 3.6.5, 3.6.9 | |
| D874d-32 | 3.1.3, 3.2.2, 3.3.6, 3.9.1 | |
| D874d-33 | 3.4.9, section 6, section 8 | |
| D874d-34 | 3.2.2, 3.2.6, 3.4.4 | |
| D874d-35 | 3.5.1, 3.6 | |
| D874d-36 | 3.3.2 (location) | Name and format superseded by -42 |
| D874d-37 | section 2 | |
| D874d-38 | | Session only (the session's `/delegate` changes) |
| D874d-39 | | Superseded by -41 |
| D874d-40 | | Session only |
| D874d-41 | 3.2.2, 3.2.4, 3.3.5, 3.8 | |
| D874d-42 | 3.3.2, 3.8 | The AAR file part superseded by -47 |
| D874d-43 | 3.2.1, 3.2.2, 3.6.7 | |
| D874d-44 | 3.5.5, 3.6.1 | The export is untracked (-52) |
| D874d-45 | section 8 | |
| D874d-46 | | Session only (issue v4.1) |
| D874d-47 | 3.2.6, 3.4.1, 3.4.7 | |
| D874d-48 | 3.6.1 | |
| D874d-49 | 3.9.4, section 8 | |
| D874d-50 | 3.4.1 | |
| D874d-51 | 3.5.5 | |
| D874d-52 | 3.5.5, 3.6.8, section 7 | |
| D874d-53 | 3.5.5, 3.8 | |
| D874d-54 | 3.5.6, section 7 | |
| D874d-55 | 3.2.1 (S-18) | Its brief part superseded by D0036-11 and D0036-12 (a brief has neither items nor `provenance`) |
| D874d-56 | 3.2.2 (S-19) | |
| D874d-57 | 3.6.9, section 5 | |
| D874d-58 | section 7 | |
| D874d-59 | section 8 (the RFC and the plan of v1.x) | Session only (commit 419d32dd) |
| D874d-60 | section 8 | The plan of v1.x is deleted (D0036-10); the decision applies to the new plan |
| D874d-61 | 3.5.6, section 8 | |
| D874d-62 | | Superseded by -66 |
| D874d-63 | | Session only (issue body v5.3) |
| D874d-64 | 3.1.3, 3.3.10, 3.9.1, 3.9.2 | |
| D874d-65 | 3.1.3, section 5, S-8 | Superseded by D0036-11 (no `artifacts` node) |
| D874d-66 | section 2, D874d-30 above | |
| D874d-67 | section 2 | And the implementation (section 8) |
| D874d-68 | section 8 (the RFC and the plan of v1.x) | |
| D874d-69 | section 8 (the RFC and the plan of v1.x) | Session only |
| D874d-70 | 3.1.3, 3.3.10, section 5 | "`return` becomes `deliverables[]`, structured to match the RFC" superseded in part by D0036-12 (`{number, text}`); the removal of `ambiguities`, `access`, `name_prefix` and `duties` stands |
| D874d-71 | | The brief it placed in the briefs directory was deleted (D0036-10) |
| D874d-72 | section 2, 3.3.2, 3.3.2a, 3.8, section 7 | |
| D874d-73 | 3.3.2, section 7 | |
| D874d-74 | section 2, 3.3.2, section 7 | |
| D874d-75 | | Session only (the relaunch of the consistency review) |
| D874d-76 | 3.3.2a | |
| D874d-77 | | Session only (the false-positive report) |

Decisions of session 86d6da03, with the commander's words verbatim (`L<n>` is a line of that session's transcript):

| Decision | Decision and the commander's words | Carried in |
| --- | --- | --- |
| D0036-1 | The implementing mission is not launched yet. L95: "dont launch the missin yet." | section 8 |
| D0036-2 | The mission is carried out from the same brief, `briefs/874d-2-structured-reports-brief.json`, which keeps the provenance of session dbd05b0c; the session agent of a later session may carry it out itself, with no delegate. L95: "we dont want to launch a new brief, we will be using the the same brief, we may be the executing agent on the mission (no delegate). rfc 1) no" (answering R0036-1, which proposed a new version describing session 86d6da03) | Superseded by D0036-10 (the brief was deleted) |
| D0036-3 | The specified task (ST) replaces the work package (WP); its id is `ST<sid4>-<n>`, with `<sid4>` from the session in which it was created. L243: "i hate WP, we are not using it."; L518: "Specified task it is, thats a decisioin.  ST for short.  same `ST<SID4>-<num>` naming convention as session RFIs and Decisions.  the sid4 comes from the sessionid where that task was originally created, should match the briefing file name." | section 2, 3.2.4, 3.8, S-27 |
| D0036-4 | A `/brief` skill and a brief rule are built for how briefs are written. L1477: "we need a /brief skill for how to write them and a rule." | 3.3.7, 3.3.8, section 8 |
| D0036-5 | A brief does not reference plan files by line number. L1477: "the brief should not be using plan file references with line numbers.  thats a mess." | section 1, 3.3.6, 3.3.9 |
| D0036-6 | This RFC specifies the brief rule and the `/brief` skill. L1477: "the RFC needs to include the spec for the brief rule and skill"; L1765: "the rfc needs to define the /brief skill." and "all of this should be capture in the RFC." | 3.3 |
| D0036-7 | A brief comes before the plan; an agent produces the plan from it. L1491: "a brief should come before the plan"; L1765: "used to prepare a JSON file to be used by an agent to produce a plan for execution." | section 1, 3.3.1, 3.3.8, 3.3.9 |
| D0036-8 | A brief is prepared in an interactive question-and-answer session between the user and an agent. L1491: "it should be sort of like a q&a session with the commander"; L1765: "the skill will be an interactive session between the user and an agent". L1491 also lists what the agent documents ("everything implied/assumed/learned along the way as well as decisioins"): that list is superseded in part by D0036-11, whose nodes hold assumptions and decisions but nothing implied or learned | section 2, 3.3.1, 3.3.7, 3.3.8 |
| D0036-9 | A brief has six nodes, `objectives`, `constraints`, `assumptions`, `decisions`, `artifacts` and `deliverables`; `objectives` and `deliverables` are required, and the other four can be empty. L1649: "lets cut it down to objectives, constraints, assumptions, decisiions, artifacts, deliverables. objectives and deliverables are the onlhy MUST field.  constraints, assumptions, decisions, artifacts, can all be empty.  thats a decision." | Superseded by D0036-11 and D0036-12 |
| D0036-10 | The implementing mission's brief and its plan are deleted. L1731: "let's delete the brief and the plan that go along with it." | header, section 8, section 7 |
| D0036-11 | A brief collects objectives, RFIs with their answers, decisions, assumptions, constraints and deliverables; every node is optional except `objectives`, which holds one or more entries. L1765: "the brief JSON needs to collect objectives, RFCs, their answers, decisions, assumptions, constraints, deliverables.  All top level nodes are optional except for objectives, which needs 1 or more entry." | 3.1.2, 3.1.3, 3.1.4, 3.3.3, S-28 |
| D0036-12 | An objective is a number and a text; an RFI a number, a question and an answer; an assumption, a decision, a constraint and a deliverable each a number and a text. L1765: "the objectives just need an objective number and a text field to describe the objective.  the rfcs need to include the rfc number, question and answer of each one.  the assumptions just number and text, the decisions just number and text, the assumptions just number and text, the constraints just number and text, the deliverables just number and text." | 3.1.1, 3.1.2, 3.2.6, 3.3.4, 3.3.5, S-26, S-29 |
| D0036-13 | The `/brief` skill instructs the agent to guide the user through a question-and-answer session of targeted questions that remove ambiguity, both in what to do and how to do it. L1765: "the skill should instruct the agent to guide the user through a q&a session where the agent asks targeted questions that remove ambiguity, both in what to do and how to do it." | 3.3.7 |
