---
paths:
  - scripts/setup-*
  - scripts/aitools-install.*
  - scripts/build-deploy.sh
---

## Tool Lifecycle (this repo)

### Intent

#### Purpose

Enforce hard-stop tool lifecycle gates in `aitools` before editing setup
scripts or onboarding artifacts.

#### Scope

Phase 2 gate, Under Evaluation guard, upgrade policy and closed exceptions,
Incident `#186` migration gate, and skill triggers.

#### Audience

Agents onboarding, fixing, or migrating managed tools in `aitools`.

### Hard-stop gates

- **Phase 2 gate**: After trial install, STOP for explicit commander approval
  before Phase 3+; never batch Phase 2 with Phase 3+.
- **Under Evaluation guard**: Tools with `evaluating` on all platforms MUST NOT
  appear in `scripts/`, `aitools-install.*`, `shared/shell/`,
  `build-deploy.sh`, or the Managed CLI Tools table.
- **Already-installed upgrades**: Setup scripts and inline steps MUST upgrade
  already-installed tools on rerun (no silent skip). Closed `# Upgrade-Policy:`
  exceptions (in `/tool-registry` `updatePolicy` and script header):
  `vendor-auto-update` (GUI apps; companion CLIs still upgrade) and
  `supply-chain-hash-pin`.
- **Migration gate (Incident `#186`)**: Changing a tool's install method
  requires `/tool-eval` even if the target manager is already approved.

### Skill triggers

- `/tool-eval` (evaluation and principles), `/tool-adopt` (onboarding, project
  skill), `/tool-registry` (registry reads/writes; never direct JSON).
