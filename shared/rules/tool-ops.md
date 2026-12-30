## Tool Operations

### Intent

#### Purpose

Prevent assumptions about managed-tool behavior by requiring verification via
`/tool-ops`.

#### Scope

Operational check principle, `/tool-ops` trigger, and governed-data gate.

#### Audience

Every agent relying on or updating managed-tool behavior in any repo.

### Governing principle

Before assuming how a managed tool behaves — settings, hooks, permissions,
limits, or doc access — check its ops reference via `/tool-ops`. The assumption
is the failure mode.

### Trigger and access gate

Invoke `/tool-ops` when checking or updating tool operational metadata,
governance modes, hooks, or doc access, or on `/tool-ops`. Read and write
tool-ops metadata only through `/tool-ops`; never access the registry directly.
