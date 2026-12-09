# aitools 2.0 guiding principles

v2.0 (2026-12-09). Proposed; the commander ratifies by version.

## What aitools 2.0 is

aitools 2.0 is three things for a user and every agent harness they work with:

1. **Context management.** Artifacts that give each agent the right context
   at the right time: within a session, across compaction, from agent to
   agent, across sessions, across repos, and for the whole user.
2. **Tool lifecycle management.** Evaluate, install, configure, update and
   retire the AI tools agents depend on, the same way on every OS.
3. **Provisioning and sync.** Deliver both to every machine and environment
   the user works in, and keep them aligned automatically.

It serves individual users, is built for others to adopt, and is
self-contained. Teams are aitools 3.0.

## Principles

### How we write

- **Positive statements** - Say what is and what to do. A correction becomes the corrected fact.
- **Artifacts are code** - Text that shapes agent behaviour is tested for its effect before it ships.
- **Evidence over claims** - Every finding cites its source; every check proves it can fail.
- **Written for anyone** - The human is named by role; personal settings live in the user's own overlay.

### Context management

- **Small at the start** - Load a small kernel; load each skill, reference and reminder when it is needed.
- **Fits the harness** - Every artifact fits the limits of the harness that loads it, compaction included.
- **Handoffs are files** - A delegate gets one task as a brief and returns a short status, its full report on disk.
- **Intent down, evidence up** - The delegating agent owns intent and review; the delegate owns initiative and its after action review.
- **One home per fact** - Each piece of knowledge lives in one place, chosen by its next reader, and is retired when replaced.
- **One source, every harness** - Each artifact is written once in harness-neutral language; thin adapters carry each harness's differences.

### Tool lifecycle management

- **Prefer the platform** - Use what the harness provides; build only the gap it leaves.
- **One lifecycle** - Every tool passes the same evaluation and lifecycle gates on every OS.

### Provisioning and sync

- **Day one works** - A new user on a fresh machine succeeds with one command.
- **Ship releases** - Machines install tagged releases; unreleased work is opt-in.
- **Product, not state** - The product repo holds the product; session state lives in the user's private store.
- **Safe by default** - Hooks run installed code, and data leaves the machine only after redaction.

### How we change aitools

- **Measure the outcome** - A change to method is judged by its effect on agents and on the user's time.
- **Every rule a check** - A rule a machine can check runs as a check in CI.

## Why positive statements

After a correction, agents tend to write the negation of the old error into
the artifact, to show they heard it. The reader meets the error for the
first time in that negation. superpowers measured the same effect: a
prohibition kept unwanted content in play more than a plain recipe did. So
every aitools artifact states what is.

## Where the detail lives

- `principle-candidates.md`: 86 detailed candidates with their evidence and
  the decisions still open.
- `superpowers-study.html`: the study behind them.
