## Investigate

**Intent**: **Purpose**: Govern when every agent invokes `/investigate`.
**Scope**: The trigger directive only. NOT the investigation process
(`/investigate` skill). NOT incident filing (`/incident`, aitools
sessions only). **Audience**: Every agent, every session.

### When to invoke /investigate

Invoke `/investigate` when ANY of these arise:

- A rule was violated, a hook blocked a violation, or a check script
  flagged a failure
- A deployment failed, a bug recurred, or a process broke down
- The user asks what happened, why something broke, or for a
  postmortem
- A near-miss: something almost went wrong but was caught
- Ordinary debugging of a known tool is underway
- User says `/investigate`

Load `/investigate` to supplement ordinary debugging. Keep
tool-specific debugging with the tool skill. `/investigate` is not
the only debugging mechanism.

Do not invoke it for planned refactoring (`/planning`), or for
filing an incident (`/incident`, aitools sessions only).
