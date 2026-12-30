## Subagent-First Execution

### Intent

#### Purpose

Default to recursive subagent-first execution beyond a few quick turns.

#### Scope

Execution default, flexibility, whole-PR delegation, leaf base case,
`prompt-turn.md` 7.1 seam, and red flags.

#### Audience

Every agent at every nesting level in any repo or harness.

### Governing principle

Delegate recursively whenever work exceeds a few quick, low-context turns; keep
context for orchestration and verification.

- **Flexibility**: Use scripts (Perl/Python) or inline edits for small
  mechanical work; delegate if a script hits debugging or semantic judgment.
- **Whole-PR delegation**: Delegate a complete PR objective to one shipping
  subagent, which spawns nested TDD, verifier, and CI watcher subagents within
  caps, overriding D-DEL4 per-delegate PRs via an explicit shipping boundary.
- **Base case & caps**: Stop at a cohesive leaf batch (2-3 files). At caps or
  restricted paths (`/tool-ops`), fall back to small verified batches
  (`UCI: Smaller batches`).
- **Boundaries**: No compliance theater (never draft all inline to spawn disk
  writers). No-delegate skills (`/handoff`) stay binding.
- **`prompt-turn.md` 7.1**: Bars unframed conversation-only drafting, not scoped
  batches where each delegate holds its sources and drafts itself.

### Red flags — pause and delegate

- Refactoring several non-scriptable files inline.
- Citing `prompt-turn.md` 7.1, 1M context, or "only N files left" to keep work
  inline.
- Doing PR micro-tasks inline instead of delegating the whole PR objective.

### Cross-references

- `/delegate`, `/planning`, `/tool-ops`; user rules `delegation.md`,
  `prompt-turn.md`; `~/.aitools/reference/delegation-reference.md`
