## Glossary (this repo)

**Intent**: **Purpose**: List every governed term, base artifact,
and scope modifier so agents always have them in context. **Scope**:
The word list only. NOT the definitions (use `/glossary` skill).
NOT the composition convention (see
`@reference/framework-governed-vocabulary.md`). **Audience**: Every
agent, every session.

### Scope modifiers

project
shared
dotprofile
user

### Base artifacts

alias
claude
config
hook
rule
skill

### Terms

accept & adopt
adoption
after action review
AAR
agent
aitools
aitools config
aitools repo
ambiguity
Anthropic
Claude Code
CC
Antigravity
AGY
antigravity plugin
artifact
audience
audit
auto-merge menu
bootstrap rule
configuration
controlled distribution
context rot
created
cross-reference
cursor rule
deployment scope
design principle
DP
detection
detection signature
deliverable
deviation
discovery context
discovery-to-continuation cycle
DTCC
discipline
dotprofile repo
drift
environment
expected
fact
file classification
finding
framework
gap
governed file
governed vocabulary
Grok Build
agent CLI
Cursor CLI
harness
impact
incident
insight
install provenance
intelligence
intelligence type
intent
intent scope
intent verification
key decision
KD
machine alias
machine id
machine profile
managed tool
merge-conflict menu
observation
operational learning
OL
orchestration
platform
preserved
prevention
process deviation
profile
proposal
provenance
project coaching item
PCI
project standing order
PSO
purpose
recovered
registry
running estimate
scope creep
skill-as-capability
skipped
SITREP
SPOTREP
state audit
suggested resolution
surfacing duty
session RFI
disciplined initiative
The Commander
three-layer governance
tool adoption
tool exception
trigger
update channel
updated
user coaching item
UCI
user standing order
USO
verified

accepting session
assumption
blast radius
blocker
cross-boundary
delegating agent
delegate
delegation duty
fan-out
friction
handoff
harness files
lifecycle transition
main effort
mission brief
mission order
removed
retired
situation assessment
specified task
ST
thinking along
trigger directive

### When to invoke /glossary

Invoke the `/glossary` skill (not the raw JSON file) when ANY of
these arise in conversation:

- Checking whether a term is governed
- Discussing what to name a concept
- Resolving a terminology ambiguity (two words for same thing, or
  one word with two meanings)
- Adding a new governed term
- User mentions "glossary", "governed term", "vocabulary", or asks
  "what should we call X?"

The skill provides the governed PROCESS (check rule, check JSON,
determine type, write both entries as a version, list them under
"Review after"). Reading the file directly bypasses that process.

Definitions: `/glossary` skill
Composition: `@reference/framework-governed-vocabulary.md`
